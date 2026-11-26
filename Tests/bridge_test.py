import http.client
import json
from pathlib import Path
import ssl
import subprocess
import struct
import sys
import tempfile
import threading
import shlex
import unittest
import zlib
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "MacBridge"))
import bridge


class ConnectionTests(unittest.TestCase):
    def test_pair_capture_keys_and_reject_unauthorized_requests(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            cert, key = bridge.certificate(root, "127.0.0.1")
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            tls.load_cert_chain(cert, key)
            with bridge.Bridge(("127.0.0.1", 0), tls, root / "pair") as service:
                thread = threading.Thread(target=service.serve_forever)
                thread.start()
                ssl_context = ssl.create_default_context(cafile=str(cert))
                commands = []
                capture_timeouts = []

                def adb(*args, transport, timeout=bridge.ADB_TIMEOUT):
                    commands.append((transport, *args))
                    if args[0] == "exec-out":
                        capture_timeouts.append(timeout)
                        return bridge.PNG + b"test"
                    self.assertEqual(timeout, bridge.ADB_TIMEOUT)
                    return b""

                devices = (b"List of devices attached\n"
                           b"emulator-5554 device model:atv transport_id:10\n"
                           b"emulator-5556 device model:atv transport_id:11\n"
                           b"emulator-5558 device model:atv transport_id:12\n"
                           b"emulator-5560 offline transport_id:13\n"
                           b"physical device model:phone transport_id:14\n")

                def adb_server(*args):
                    if args == ("devices", "-l"):
                        return devices
                    self.assertEqual(args, ("-s", args[1], "emu", "avd", "name"))
                    return {
                        "emulator-5554": b"TV_Alpha",
                        "emulator-5556": b"TV_Beta",
                        "emulator-5558": b"Pixel 9 (API 35)",
                    }[args[1]] + b"\nOK"

                def send(method, path, data=None, token=None, origin=None,
                         target=("emulator-5554", "TV_Alpha", "10")):
                    connection = http.client.HTTPSConnection("127.0.0.1", service.server_port, context=ssl_context, timeout=4)
                    headers = {}
                    if data is not None:
                        headers["Content-Type"] = "application/json"
                    if token:
                        headers["Authorization"] = "Bearer " + token
                    if origin:
                        headers["Origin"] = origin
                    if target:
                        headers.update(zip(("X-Emulator-Serial", "X-Emulator-Name", "X-Emulator-Transport"), target))
                    try:
                        connection.request(method, path, json.dumps(data) if data is not None else None, headers)
                        result = connection.getresponse()
                        return result.status, result.read() if result.status == 200 else b""
                    finally:
                        connection.close()

                try:
                    with patch.object(bridge, "adb", adb), patch.object(bridge, "adb_server", adb_server):
                        self.assertEqual(send("GET", "/frame")[0], 403)
                        self.assertEqual(send("GET", "/emulators")[0], 403)
                        self.assertEqual(send("POST", "/key", {"key": "ok"})[0], 403)
                        self.assertEqual(send("POST", "/pair", {"code": "yanlis"})[0], 403)
                        code = service.pair_code
                        status, data = send("POST", "/pair", {"code": code})
                        self.assertEqual(status, 200)
                        token = json.loads(data)["token"]
                        self.assertEqual(send("POST", "/pair", {"code": code})[0], 403)
                        self.assertEqual(send("GET", "/frame", token=token, origin="https://example.org")[0], 403)
                        self.assertEqual(send("POST", "/key", {"key": ["ok"]}, token)[0], 400)
                        self.assertEqual(send("POST", "/key", {"key": "Home"}, token)[0], 400)
                        self.assertEqual(send("POST", "/text", {"text": "test"})[0], 403)
                        for invalid in ["", "a" * 33, "a\nb", "ç"]:
                            self.assertEqual(send("POST", "/text", {"text": invalid}, token)[0], 400)
                        self.assertEqual(commands, [])
                        self.assertEqual(send("GET", "/frame", token=token), (200, bridge.PNG + b"test"))
                        self.assertEqual(send("POST", "/key", {"key": "ok"}, token)[0], 200)
                        self.assertIn((10, "shell", "input", "keyevent", "23"), commands)
                        self.assertEqual(send("POST", "/key", {"key": "left"}, token)[0], 429)
                        service.last_key = 0
                        self.assertEqual(send("POST", "/text", {"text": "Ab12 %s &'"}, token)[0], 200)
                        words = [shlex.split(args[-1])[0] for args in commands if args[1:4] == ("shell", "input", "text")]
                        self.assertEqual(words, ["Ab12%s", "%", "s%s&'"])
                        for key, android_key in [("delete", "67"), ("enter", "66")]:
                            service.last_key = 0
                            self.assertEqual(send("POST", "/key", {"key": key}, token)[0], 200)
                            self.assertEqual(commands[-1], (10, "shell", "input", "keyevent", android_key))
                        service.last_key = 0
                        recorded = list(commands)
                        self.assertEqual(send("GET", "/frame", token=token, target=None)[0], 409)
                        self.assertEqual(send("POST", "/text", {"text": "42"}, token, target=None)[0], 409)
                        self.assertEqual(commands, recorded)
                        status, inventory = send("GET", "/emulators", token=token)
                        self.assertEqual(status, 200)
                        self.assertEqual(json.loads(inventory)["emulators"], [
                            {"serial": "emulator-5558", "name": "Pixel 9 (API 35)", "transport": 12},
                            {"serial": "emulator-5554", "name": "TV_Alpha", "transport": 10},
                            {"serial": "emulator-5556", "name": "TV_Beta", "transport": 11},
                        ])
                        prova = ("emulator-5554", "TV_Alpha", "10")
                        demo = ("emulator-5556", "TV_Beta", "11")
                        self.assertEqual(send("GET", "/frame", token=token, target=prova)[0], 200)
                        self.assertEqual(commands[-1], (10, "exec-out", "screencap", "-p"))
                        service.last_key = 0
                        self.assertEqual(send("POST", "/key", {"key": "ok"}, token, target=demo)[0], 200)
                        self.assertEqual(commands[-1], (11, "shell", "input", "keyevent", "23"))
                        pixel = ("emulator-5558", "Pixel 9 (API 35)", "12")
                        self.assertEqual(send("GET", "/frame", token=token, target=pixel)[0], 200)
                        self.assertEqual(commands[-1], (12, "exec-out", "screencap", "-p"))
                        self.assertEqual(capture_timeouts[::2], [10] * 3)
                        self.assertTrue(all(0 < timeout <= 10 for timeout in capture_timeouts[1::2]))
                        with patch.object(bridge, "selected_adb") as selected:
                            selected.return_value.side_effect = subprocess.TimeoutExpired("screencap", 10)
                            self.assertEqual(send("GET", "/frame", token=token, target=pixel)[0], 503)
                            selected.return_value.assert_called_once_with("exec-out", "screencap", timeout=10)
                        self.assertEqual(send("GET", "/frame", token=token, target=pixel)[0], 200)
                        service.last_key = 0
                        self.assertEqual(send("POST", "/text", {"text": "42"}, token, target=pixel)[0], 200)
                        self.assertEqual(commands[-1], (12, "shell", "input", "text", "42"))
                        recorded = list(commands)
                        for invalid_target in [
                            ("emulator-5554", "TV_Alpha", "11"),
                            ("emulator-5554", "TV_Beta", "10"),
                            ("emulator-5558", "Other_AVD", "12"),
                            ("emulator-5558", "Pixel/9", "12"),
                            ("emulator-5560", "Pixel 9 (API 35)", "13"),
                            ("physical", "TV_Alpha", "14"),
                         ]:
                            service.last_key = 0
                            self.assertEqual(send("POST", "/text", {"text": "42"}, token, target=invalid_target)[0], 409)
                        self.assertEqual(commands, recorded)
                        with patch.object(bridge, "adb_server", return_value=devices.replace(b"transport_id:10", b"transport_id:20")):
                            self.assertEqual(send("GET", "/frame", token=token, target=prova)[0], 409)
                        self.assertEqual(commands, recorded)
                        service.avd_name_filter = "TV_Alpha"
                        status, inventory = send("GET", "/emulators", token=token)
                        self.assertEqual(status, 200)
                        self.assertEqual(json.loads(inventory)["emulators"], [
                            {"serial": "emulator-5554", "name": "TV_Alpha", "transport": 10},
                        ])
                        self.assertEqual(send("POST", "/key", {"key": "ok"}, token, target=demo)[0], 409)
                        self.assertEqual(commands, recorded)
                        self.assertEqual((root / "pair").stat().st_mode & 0o777, 0o600)
                finally:
                    service.shutdown()
                    thread.join()

    def test_adb_forwards_frame_deadline_without_changing_default(self):
        with patch.object(bridge.subprocess, "run") as run:
            bridge.adb("exec-out", "screencap", "-p", transport=17, timeout=bridge.FRAME_CAPTURE_TIMEOUT)
            self.assertEqual(run.call_args.kwargs["timeout"], 10)
            bridge.adb("shell", "input", "keyevent", "23", transport=17)
            self.assertEqual(run.call_args.kwargs["timeout"], 3)

    def test_preview_samples_raw_rgb_pixels_and_bounds_its_size(self):
        red, green = bytes((255, 0, 0, 255)), bytes((0, 255, 0, 255))
        raw = struct.pack("<4I", 1920, 2, 1, 1) + (red + green) * 1920
        image = bridge.encode_preview(raw)
        self.assertEqual(struct.unpack_from(">II", image, 16), (960, 1))
        size = struct.unpack_from(">I", image, 33)[0]
        self.assertEqual(zlib.decompress(image[41:41+size]), b"\0" + bytes((255, 0, 0)) * 960)
        self.assertIsNone(bridge.encode_preview(raw[:-1]))


if __name__ == "__main__":
    unittest.main()
