"""iPhone companion bridge. The existing loopback-only browser service is independent."""
import argparse
import hashlib
from functools import partial
import http.server
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import shlex
import shutil
import ssl
import struct
import subprocess
import tempfile
import threading
import time
from urllib.parse import urlencode
import zlib

PORT = 8784
ADB_TIMEOUT = 3
FRAME_CAPTURE_TIMEOUT = 10
PREVIEW_EDGE = 960
ADB = None
PROJECT_STATE = Path(__file__).resolve().parents[1] / ".local" / "bridge"
PRIVATE = tuple(map(ipaddress.ip_network, ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))
KEYS = dict(zip(("up", "down", "left", "right", "ok", "back", "play", "pause", "delete", "enter"),
                (19, 20, 21, 22, 23, 4, 126, 127, 67, 66)))
BEARER = re.compile(r"Bearer ([A-Za-z0-9_-]{43})")
SERIAL_PATTERN = re.compile(r"emulator-[0-9]{4,5}")
AVD_PATTERN = re.compile(r"[A-Za-z0-9_.() -]+")
PNG = b"\x89PNG\r\n\x1a\n"


def adb_server(*args, timeout=ADB_TIMEOUT):
    return subprocess.run([ADB, *args], check=True, capture_output=True, timeout=timeout).stdout


def resolve_adb(override):
    if override:
        return shutil.which(override)
    for variable in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        sdk = os.environ.get(variable)
        if sdk and (candidate := shutil.which(str(Path(sdk) / "platform-tools" / "adb"))):
            return candidate
    return shutil.which("adb")


def adb(*args, transport, timeout=ADB_TIMEOUT):
    return adb_server("-t", str(transport), *args, timeout=timeout)


def avd_name(serial):
    # ADB's emulator console selects by serial rather than transport ID.
    names = adb_server("-s", serial, "emu", "avd", "name").decode(errors="replace").splitlines()
    return names[0].strip() if names else ""


class TargetUnavailable(RuntimeError):
    pass


def online_transports():
    devices = {}
    for line in adb_server("devices", "-l").decode(errors="replace").splitlines():
        fields = line.split()
        if len(fields) < 3 or not SERIAL_PATTERN.fullmatch(fields[0]) or fields[1] != "device":
            continue
        ids = [part.removeprefix("transport_id:") for part in fields[2:] if part.startswith("transport_id:")]
        if len(ids) == 1 and re.fullmatch(r"[0-9]{1,10}", ids[0]):
            devices[fields[0]] = int(ids[0])
    return devices


def list_emulators(avd_name_filter=None):
    targets = []
    for serial, transport in online_transports().items():
        try:
            name = avd_name(serial)
        except subprocess.SubprocessError:
            continue
        if AVD_PATTERN.fullmatch(name) and (avd_name_filter is None or name == avd_name_filter):
            targets.append({"serial": serial, "name": name, "transport": transport})
    return sorted(targets, key=lambda target: (target["name"], target["serial"]))


def selected_adb(headers, avd_name_filter=None):
    serial = headers.get("X-Emulator-Serial")
    name = headers.get("X-Emulator-Name")
    transport = headers.get("X-Emulator-Transport")
    if (not SERIAL_PATTERN.fullmatch(serial or "") or not AVD_PATTERN.fullmatch(name or "")
            or not re.fullmatch(r"[0-9]{1,10}", transport or "")):
        raise TargetUnavailable("Emülatör kimliği geçersiz.")
    if avd_name_filter is not None and name != avd_name_filter:
        raise TargetUnavailable("Emülatör başlatılan hedefle eşleşmiyor.")
    transport_id = int(transport)
    if online_transports().get(serial) != transport_id:
        raise TargetUnavailable("Emülatör bağlantısı değişti.")
    if avd_name(serial) != name:
        raise TargetUnavailable("Emülatör adı değişti.")
    return partial(adb, transport=transport_id)


def encode_preview(raw):
    if len(raw) < 12:
        return None
    width, height, pixel_format = struct.unpack_from("<III", raw)
    # ADB screencap emits packed RGBA_8888 or RGBX_8888, optionally with a colorspace field.
    if not (0 < width <= 4096 and 0 < height <= 4096 and pixel_format in (1, 2)):
        return None
    header_size = len(raw) - width * height * 4
    if header_size not in (12, 16) or (header_size == 16 and struct.unpack_from("<I", raw, 12)[0] not in (0, 1)):
        return None

    step = (max(width, height) + PREVIEW_EDGE - 1) // PREVIEW_EDGE
    output_width = (width + step - 1) // step
    output_height = (height + step - 1) // step
    row_size = width * 4
    rows = bytearray()
    row = bytearray(1 + output_width * 3)  # PNG filter byte followed by RGB.
    for y in range(0, height, step):
        offset = header_size + y * row_size
        for channel in range(3):
            row[1 + channel::3] = raw[offset + channel:offset + row_size:4 * step]
        rows.extend(row)

    def chunk(kind, payload):
        return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))

    header = struct.pack(">IIBBBBB", output_width, output_height, 8, 2, 0, 0, 0)
    return PNG + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows, 1)) + chunk(b"IEND", b"")


def capture_frame(run):
    deadline = time.monotonic() + FRAME_CAPTURE_TIMEOUT
    raw = run("exec-out", "screencap", timeout=FRAME_CAPTURE_TIMEOUT)
    image = encode_preview(raw)
    if image is None:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise subprocess.TimeoutExpired("screencap", FRAME_CAPTURE_TIMEOUT)
        image = run("exec-out", "screencap", "-p", timeout=remaining)
    if not image.startswith(PNG) or len(image) > 8_000_000:
        raise RuntimeError("Invalid frame")
    return image


def input_text(text, run):
    # Android input text interprets %s as space. A literal % is sent separately.
    for part in re.split(r"(%)", text):
        if part:
            run("shell", "input", "text", shlex.quote(part.replace(" ", "%s")))


def private_write(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stage:
        stage.write(data)
        staged = Path(stage.name)
    staged.replace(path)


def certificate(directory, address):
    cert, key = directory / "server.pem", directory / "server-key.pem"
    if not cert.is_file() or not key.is_file():
        subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                        "-days", "30", "-subj", "/CN=TV Remote Bridge",
                        "-addext", f"subjectAltName=IP:{address}",
                        "-addext", "extendedKeyUsage=serverAuth",
                        "-keyout", str(key), "-out", str(cert)],
                       capture_output=True, check=True, timeout=10)
    return cert, key


class Bridge(http.server.ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, address, tls, bearer_path, avd_name_filter=None):
        super().__init__(address, Handler)
        self.tls = tls
        self.avd_name_filter = avd_name_filter
        self.bearer_path = bearer_path
        self.bearer = bearer_path.read_text().strip() if bearer_path.exists() else ""
        self.pair_code = secrets.token_urlsafe(32)
        self.pair_deadline = time.monotonic() + 600
        self.authentication = threading.Lock()
        self.capture = threading.Lock()
        self.control = threading.Lock()
        self.sockets = threading.BoundedSemaphore(8)
        self.last_key = 0.0

    def process_request(self, request, client_address):
        if not self.sockets.acquire(blocking=False):
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except BaseException:
            self.sockets.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            request.settimeout(4)
            with self.tls.wrap_socket(request, server_side=True) as secured:
                self.finish_request(secured, client_address)
        except (OSError, TimeoutError):
            pass
        finally:
            self.shutdown_request(request)
            self.sockets.release()

    def authorized(self, header):
        match = BEARER.fullmatch(header)
        with self.authentication:
            return bool(match and self.bearer and secrets.compare_digest(match[1], self.bearer))

    def pair(self, code):
        with self.authentication:
            if not self.pair_code or time.monotonic() > self.pair_deadline:
                return None
            if not isinstance(code, str) or not code.isascii() or not secrets.compare_digest(code, self.pair_code):
                return None
            token = secrets.token_urlsafe(32)
            private_write(self.bearer_path, token.encode())
            self.bearer = token
            self.pair_code = ""
            return token


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def reply(self, status, body=None, content_type="application/json"):
        payload = body if isinstance(body, bytes) else json.dumps(body or {}).encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(payload)
        self.close_connection = True

    def valid(self):
        expected = f"{self.server.server_address[0]}:{self.server.server_port}"
        return self.headers.get("Host") == expected and self.headers.get("Origin") is None

    def allowed(self):
        return self.valid() and self.server.authorized(self.headers.get("Authorization", ""))

    def do_GET(self):
        if not self.allowed():
            return self.reply(403)
        if self.path == "/emulators":
            try:
                return self.reply(200, {"emulators": list_emulators(self.server.avd_name_filter)})
            except subprocess.SubprocessError:
                return self.reply(503)
        if self.path != "/frame":
            return self.reply(404)
        if not self.server.capture.acquire(blocking=False):
            return self.reply(429)
        try:
            run = selected_adb(self.headers, self.server.avd_name_filter)
            image = capture_frame(run)
            self.reply(200, image, "image/png")
        except TargetUnavailable:
            self.reply(409)
        except (subprocess.SubprocessError, RuntimeError):
            self.reply(503)
        finally:
            self.server.capture.release()

    def do_POST(self):
        if not self.valid() or (self.path != "/pair" and not self.allowed()):
            return self.reply(403)
        if self.path not in {"/pair", "/key", "/text"}:
            return self.reply(404)
        if self.headers.get("Transfer-Encoding") is not None or self.headers.get_content_type() != "application/json":
            return self.reply(400)
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 1 <= length <= 256:
                return self.reply(400)
            body = json.loads(self.rfile.read(length))
            if not isinstance(body, dict):
                return self.reply(400)
        except (ValueError, UnicodeError):
            return self.reply(400)
        if self.path == "/pair":
            token = self.server.pair(body.get("code")) if set(body) == {"code"} else None
            return self.reply(200, {"token": token}) if token else self.reply(403)
        if self.path == "/text":
            text = body.get("text")
            if set(body) != {"text"} or not isinstance(text, str) or not re.fullmatch(r"[ -~]{1,32}", text):
                return self.reply(400)
            command = lambda run: input_text(text, run)
        else:
            key = body.get("key")
            if set(body) != {"key"} or not isinstance(key, str) or key not in KEYS:
                return self.reply(400)
            command = lambda run: run("shell", "input", "keyevent", str(KEYS[key]))
        if not self.server.control.acquire(blocking=False):
            return self.reply(429)
        try:
            if time.monotonic() - self.server.last_key < 0.12:
                return self.reply(429)
            run = selected_adb(self.headers, self.server.avd_name_filter)
            command(run)
            self.server.last_key = time.monotonic()
            self.reply(200)
        except TargetUnavailable:
            self.reply(409)
        except (subprocess.SubprocessError, RuntimeError):
            self.reply(503)
        finally:
            self.server.control.release()


def main():
    global ADB
    parser = argparse.ArgumentParser()
    parser.add_argument("--address", required=True, type=ipaddress.IPv4Address)
    parser.add_argument("--avd", help="Only expose the Android AVD with this name.")
    parser.add_argument("--port", type=int, default=PORT)
    parser.add_argument("--adb", default=os.environ.get("KUMANDA_ADB"), help="ADB executable path or command.")
    parser.add_argument("--state-dir", type=Path, help="Separate absolute state directory for 127.0.0.1 QA.")
    args = parser.parse_args()
    if args.avd is not None and not AVD_PATTERN.fullmatch(args.avd):
        parser.error("AVD name is not supported.")
    address = str(args.address)
    home = PROJECT_STATE
    if address == "127.0.0.1":
        if args.state_dir is None or not args.state_dir.is_absolute():
            parser.error("Loopback requires an explicit absolute --state-dir.")
        home = args.state_dir.resolve()
        production_state = PROJECT_STATE.resolve()
        if home.is_relative_to(production_state) or production_state.is_relative_to(home):
            parser.error("Loopback must use a separate state directory outside project bridge state.")
    elif args.state_dir is not None or not any(args.address in network for network in PRIVATE):
        parser.error("Use the Mac's private IPv4 Wi-Fi address for LAN access. --state-dir is loopback-only.")

    ADB = resolve_adb(args.adb)
    if ADB is None:
        parser.error("ADB not found. Set --adb, KUMANDA_ADB, ANDROID_HOME, ANDROID_SDK_ROOT or PATH.")

    os.umask(0o077)
    home.mkdir(parents=True, exist_ok=True)
    address_dir = home / address
    address_dir.mkdir(exist_ok=True)
    cert, key = certificate(address_dir, address)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version = ssl.TLSVersion.TLSv1_2
    tls.load_cert_chain(cert, key)
    der = ssl.PEM_cert_to_DER_cert(cert.read_text())
    pin = hashlib.sha256(der).hexdigest()
    with Bridge((address, args.port), tls, address_dir / "paired-client", args.avd) as bridge:
        pairing = "tvremote://pair?" + urlencode(
            dict(host=address, port=bridge.server_port, pin=pin, code=bridge.pair_code)
        )
        png = home / "Eslesme.png"
        qr_generator = Path(__file__).with_name("QR.swift")
        with tempfile.TemporaryDirectory(dir=home) as folder:
            qr = Path(folder) / "pair.png"
            subprocess.run(["/usr/bin/swift", str(qr_generator), str(qr)],
                           input=pairing, text=True, capture_output=True, check=True, timeout=40)
            private_write(png, qr.read_bytes())
        print("Mac köprüsü hazır. Eşleşme QR dosyası: " + str(png), flush=True)
        bridge.serve_forever()


if __name__ == "__main__":
    main()
