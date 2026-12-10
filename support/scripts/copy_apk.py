#!/usr/bin/env python3
"""Copy the already-compiled debug APK into the repo for direct download.

Usage (after compiling with compile_applet / flutter build apk --debug):
    python3 support/scripts/copy_apk.py

Copies app/build/outputs/apk/debug/app-debug.apk to:
    ./LocalSend.apk
    ./releases/LocalSend.apk
Both paths are whitelisted in .gitignore so they can be committed.
No GitHub Actions workflow is used.
"""
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SRC = ROOT / "app" / "build" / "outputs" / "apk" / "debug" / "app-debug.apk"

def main() -> None:
    if not SRC.is_file():
        raise SystemExit(f"Compiled APK not found: {SRC}\nBuild it first, then re-run this script.")
    for dest in (ROOT / "LocalSend.apk", ROOT / "releases" / "LocalSend.apk"):
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(SRC, dest)
        print(f"Copied {SRC} -> {dest} ({dest.stat().st_size} bytes)")

if __name__ == "__main__":
    main()
