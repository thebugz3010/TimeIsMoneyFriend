"""Zip the add-on for installation.

Creates dist/TimeIsMoneyFriend-<version>.zip containing the
TimeIsMoneyFriend folder. To install, extract the zip into
    <WoW folder>\\<game folder>\\Interface\\AddOns\\
so you end up with Interface\\AddOns\\TimeIsMoneyFriend\\TimeIsMoneyFriend.toc

Usage:
    python tools/package.py
    python tools/package.py --install "C:\\...\\Interface\\AddOns"   # also extract there

Only the Python standard library is needed.
"""
import argparse
import os
import re
import shutil
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON = "TimeIsMoneyFriend"
SKIP = {".DS_Store", "Thumbs.db"}


def version():
    with open(os.path.join(ROOT, ADDON, ADDON + ".toc"), encoding="utf-8") as fh:
        m = re.search(r"^## Version:\s*(\S+)", fh.read(), re.M)
    return m.group(1) if m else "dev"


def build():
    src = os.path.join(ROOT, ADDON)
    dist = os.path.join(ROOT, "dist")
    os.makedirs(dist, exist_ok=True)
    target = os.path.join(dist, f"{ADDON}-{version()}.zip")
    count = 0
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as zf:
        for folder, dirs, files in os.walk(src):
            dirs[:] = sorted(d for d in dirs if not d.startswith("."))
            for name in sorted(files):
                if name in SKIP or name.startswith("."):
                    continue
                full = os.path.join(folder, name)
                arc = os.path.relpath(full, ROOT).replace(os.sep, "/")
                zf.write(full, arc)
                count += 1
    print(f"Packed {count} files into {target}")
    return target


def install(zip_path, addons_dir):
    if not os.path.isdir(addons_dir):
        print("AddOns folder not found: " + addons_dir, file=sys.stderr)
        return False
    dest = os.path.join(addons_dir, ADDON)
    if os.path.isdir(dest):
        shutil.rmtree(dest)
    with zipfile.ZipFile(zip_path) as zf:
        zf.extractall(addons_dir)
    print("Installed into " + dest)
    return True


def main():
    ap = argparse.ArgumentParser(description="Zip the add-on.")
    ap.add_argument("--install", metavar="ADDONS_DIR", help="also extract into this Interface\\AddOns folder")
    args = ap.parse_args()
    z = build()
    if args.install and not install(z, args.install):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
