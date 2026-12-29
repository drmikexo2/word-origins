"""Deploy Word Origins, then refresh macOS Look Up helpers for this user."""

import argparse
import ctypes
import fcntl
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

PROJECT = Path(__file__).resolve().parent
BUNDLE_NAME = "Word Origins.dictionary"
BUNDLE_ID = "local.dictionary.WordOrigins"
STYLE = Path("Contents/Resources/DefaultStyle.css")


def validate_bundle(bundle):
    with (bundle / "Contents/Info.plist").open("rb") as stream:
        identifier = plistlib.load(stream).get("CFBundleIdentifier")
    if identifier != BUNDLE_ID:
        raise ValueError(f"Unexpected dictionary identifier in {bundle}: {identifier}")
    for name in ["Body.data", "KeyText.index", "KeyText.data", STYLE.name]:
        if not (bundle / STYLE.parent / name).stat().st_size:
            raise ValueError(f"Empty dictionary resource: {name}")


def install_bundle(source, destination):
    validate_bundle(source)
    if destination.exists():
        validate_bundle(destination)
        if source.samefile(destination):
            return
    # Stage on the same volume. A reader sees either complete edition.
    with tempfile.TemporaryDirectory(dir=destination.parent, prefix=".word-origins-") as tmp:
        staged = Path(tmp) / BUNDLE_NAME
        # Preserve shared APFS blocks through the final staged installation.
        copy = subprocess.run(["/bin/cp", "-cpR", source, staged], capture_output=True)
        if copy.returncode:
            subprocess.run(["/usr/bin/ditto", source, staged], check=True)
        validate_bundle(staged)
        if not destination.exists():
            staged.rename(destination)
            return
        swap = ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True).renamex_np
        swap.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
        rename_swap = 2  # RENAME_SWAP in macOS stdio.h
        if swap(os.fsencode(staged), os.fsencode(destination), rename_swap) != 0:
            raise OSError(ctypes.get_errno(), "Unable to exchange dictionary bundles")


def install_style(destination):
    validate_bundle(destination)
    source = PROJECT / "WordOrigins.css"
    target = destination / STYLE
    if target.read_bytes() == source.read_bytes():
        return
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        staged = Path(tmp) / target.name
        shutil.copy2(source, staged)
        staged.replace(target)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, help="install a compiled dictionary (default: deploy WordOrigins.css)")
    args = parser.parse_args()
    destination = Path.home() / "Library/Dictionaries" / BUNDLE_NAME
    destination.parent.mkdir(parents=True, exist_ok=True)
    directory = os.open(destination.parent, os.O_RDONLY)
    try:
        fcntl.flock(directory, fcntl.LOCK_EX)
        if args.bundle:
            install_bundle(args.bundle, destination)
        else:
            install_style(destination)
    finally:
        os.close(directory)

    print(f"Installed {'bundle' if args.bundle else 'stylesheet'} is current at {destination}", flush=True)
    # Also refresh on an unchanged deploy, so an interrupted refresh can be retried.
    subprocess.run(["/usr/bin/swift", PROJECT / "refresh_helpers.swift"], check=True)


if __name__ == "__main__":
    main()
