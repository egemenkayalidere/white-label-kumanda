#!/usr/bin/env python3
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import unicodedata

root = Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description="Yerel, markasız Xcode projesi oluştur.")
parser.add_argument("--name", help="Görünen adın ilk kısmı. Örnek: Çağrı Ev")
parser.add_argument("--bundle-id", default="org.example.tvremote")
parser.add_argument("--open", action="store_true", help="Oluşturulan projeyi Xcode’da aç.")
args = parser.parse_args()
entered = args.name if args.name is not None else input("Kumanda adı [TV]: ")
name = unicodedata.normalize("NFC", entered.strip()) or "TV"
if len(name) > 45 or any(
    unicodedata.category(character)[0] not in "LMN" and character not in " -’'"
    for character in name
):
    parser.error("Ad en çok 45 karakter olmalı ve yalnız harf, rakam, boşluk, tire veya kesme içermeli.")
if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", args.bundle_id):
    parser.error("Bundle ID ters DNS biçiminde ASCII olmalı.")
xcodegen = shutil.which("xcodegen")
if not xcodegen:
    parser.error("XcodeGen bulunamadı.")
title = f"{name} Kumandası"
spec = json.loads((root / "project.json").read_text())
spec["name"] = title
target = spec["targets"]["TVRemote"]
target["info"]["properties"]["CFBundleDisplayName"] = title
target["settings"]["base"]["PRODUCT_BUNDLE_IDENTIFIER"] = args.bundle_id
generated = root / ".local" / "project.json"
generated.parent.mkdir(exist_ok=True)
generated.write_text(json.dumps(spec, ensure_ascii=False, indent=2) + "\n")
subprocess.run([xcodegen, "generate", "--spec", str(generated), "--project-root", str(root),
                "--project", str(root)], check=True, cwd=root)
if args.open:
    subprocess.run(["/usr/bin/open", "-a", "Xcode", str(root / f"{title}.xcodeproj")], check=True)
