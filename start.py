#!/usr/bin/env python3
import argparse
import os
from pathlib import Path
import subprocess
import time


ROOT = Path(__file__).resolve().parent


def android_sdk():
    for path in (os.environ.get("ANDROID_HOME"), os.environ.get("ANDROID_SDK_ROOT"),
                 Path.home() / "Library/Android/sdk"):
        if path and all(os.access(Path(path) / tool, os.X_OK)
                        for tool in ("platform-tools/adb", "emulator/emulator")):
            return Path(path)
    raise RuntimeError("Android SDK bulunamadı. Android Studio’dan Emulator ve Platform-Tools’u kurun.")


def output(*command):
    return subprocess.check_output(command, text=True, stderr=subprocess.DEVNULL, timeout=6).strip()


def running_avds(adb):
    for line in output(adb, "devices").splitlines()[1:]:
        fields = line.split()
        if len(fields) != 2 or not fields[0].startswith("emulator-") or fields[1] != "device":
            continue
        serial = fields[0]
        try:
            name = output(adb, "-s", serial, "emu", "avd", "name").splitlines()[0]
        except (IndexError, subprocess.SubprocessError):
            continue
        yield name, serial


def main():
    parser = argparse.ArgumentParser(description="Android TV emülatörünü ve Mac köprüsünü aç.")
    parser.add_argument("--avd", help="Android Studio’daki AVD adı.")
    parser.add_argument("--address", help="Mac’in özel IPv4 adresi.")
    parser.add_argument("--port", type=int, help="Köprünün dinleme portu.")
    parser.add_argument("--state-dir", help="Loopback testi için ayrı mutlak durum yolu.")
    args = parser.parse_args()

    try:
        sdk = android_sdk()
        adb = sdk / "platform-tools/adb"
        emulator = sdk / "emulator/emulator"
        installed = output(emulator, "-list-avds").splitlines()
        running = dict(running_avds(adb))
        candidates = installed or list(running)
        name = args.avd or (candidates[0] if len(candidates) == 1 else None)
        if not name:
            choices = ", ".join(candidates)
            parser.error(f"AVD’yi --avd ile seçin. Mevcut AVD’ler: {choices}" if choices else
                         "Android Studio Device Manager’da bir Android TV AVD’si oluşturun.")
        launched = None
        if name not in running:
            if name not in installed:
                parser.error(f"AVD bulunamadı: {name}")
            log = ROOT / ".local" / "emulator.log"
            log.parent.mkdir(exist_ok=True)
            with log.open("a") as stream:
                launched = subprocess.Popen([emulator, "-avd", name], stdin=subprocess.DEVNULL,
                                            stdout=stream, stderr=subprocess.STDOUT, start_new_session=True)

        print(f"{name} bekleniyor…", flush=True)
        deadline = time.monotonic() + 150
        while time.monotonic() < deadline:
            serial = dict(running_avds(adb)).get(name)
            try:
                if serial and output(adb, "-s", serial, "shell", "getprop", "sys.boot_completed") == "1":
                    break
            except subprocess.SubprocessError:
                pass
            if launched is not None and launched.poll() is not None:
                parser.error(f"Android TV açılamadı. Emülatör günlüğü: {log}")
            time.sleep(2)
        else:
            parser.error("Android TV hazır olmadı. Android Studio’yu ve .local/emulator.log dosyasını kontrol edin.")

        command = [str(ROOT / "MacBridge/start.sh")]
        if args.address:
            command.append(args.address)
        command.extend(["--adb", str(adb), "--avd", name])
        if args.port is not None:
            command.extend(["--port", str(args.port)])
        if args.state_dir is not None:
            command.extend(["--state-dir", args.state_dir])
        os.execv(command[0], command)
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
