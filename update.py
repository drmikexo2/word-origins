"""Check the English Wiktionary extract and deploy a new Word Origins edition when needed."""

import argparse
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

from deploy import BUNDLE_NAME, PROJECT, validate_bundle

CACHE = Path.home() / "Library/Caches/WordOrigins"
INSTALLED = Path.home() / "Library/Dictionaries" / BUNDLE_NAME
SOURCE = "https://kaikki.org/dictionary/raw-wiktextract-data.jsonl.gz"
KIT_REPO = "https://github.com/SebastianSzturo/Dictionary-Development-Kit.git"
KIT_REV = "da951eefa536e65d2ec939614cd845e667b5c538"
RECEIPT = Path("Contents/Resources/edition.json")
LABEL = "local.dictionary.WordOrigins.update"


def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(4 * 1024 * 1024), b""):
            result.update(chunk)
    return result.hexdigest()


def fetch(work, redownload):
    archive = CACHE / "source.jsonl.gz"
    candidate = work / "source.gz"
    args = ["curl", "--silent", "--show-error", "--fail", "--location", "--retry", "3",
            "--connect-timeout", "30", "--speed-limit", "1024", "--speed-time", "120",
            "--remote-time", "--output", candidate, "--write-out", "%{http_code}"]
    if archive.exists() and not redownload:
        args += ["--time-cond", archive]
    status = subprocess.check_output([*args, SOURCE], text=True).strip()
    if status == "200":
        # Read to EOF before replacing a good cached edition, including gzip CRCs.
        subprocess.run(["gzip", "-t", candidate], check=True)
        candidate.replace(archive)
    elif status != "304" or not archive.exists():
        raise RuntimeError(f"Unexpected HTTP {status} fetching {SOURCE}")
    return archive


def get_kit(work):
    kit = CACHE / "kit"
    if not kit.exists():
        clone = work / "kit"
        subprocess.run(["git", "clone", "--quiet", KIT_REPO, clone], check=True)
        subprocess.run(["git", "-C", clone, "checkout", "--quiet", KIT_REV], check=True)
        clone.rename(kit)
    revision = subprocess.check_output(["git", "-C", kit, "rev-parse", "HEAD"], text=True).strip()
    if revision != KIT_REV:
        raise ValueError(f"Expected Dictionary Development Kit {KIT_REV} at {kit}")
    return kit


def edition_for(archive):
    inputs = {name: digest(PROJECT / name) for name in
              ("build.py", "lexicon.py", "incremental.py", "WordOrigins.css", "note-layouts.json")}
    return dict(source=SOURCE, sha256=digest(archive), kit=KIT_REV, inputs=inputs,
                   source_modified=datetime.fromtimestamp(archive.stat().st_mtime, timezone.utc).isoformat())


def verify_edition(work, bundle, edition):
    validate_bundle(bundle)
    verifier = work / "verify"
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-framework", "Foundation", "-framework",
                    "CoreServices", PROJECT / "verify.m", "-o", verifier], check=True)
    subprocess.run([verifier, bundle], check=True)
    (bundle / RECEIPT).write_text(json.dumps(edition, indent=2) + "\n")


def install_edition(work, bundle, edition):
    refreshed = CACHE / "refreshed.json"
    if refreshed.exists():
        refreshed.unlink()
    subprocess.run([sys.executable, PROJECT / "deploy.py", "--bundle", bundle], check=True)
    marker = work / "refreshed.json"
    marker.write_text(json.dumps(edition))
    marker.replace(refreshed)


def update(work, force, redownload):
    archive = fetch(work, redownload)
    edition = edition_for(archive)
    receipt = INSTALLED / RECEIPT
    refreshed = CACHE / "refreshed.json"
    if not force and receipt.exists() and json.loads(receipt.read_text()) == edition:
        validate_bundle(INSTALLED)
        if refreshed.exists() and json.loads(refreshed.read_text()) == edition:
            print("Installed Word Origins is current.", flush=True)
            return
        bundle = INSTALLED  # Retry a previously interrupted helper refresh.
    else:
        kit = get_kit(work)
        print(f"Building the extract dated {edition['source_modified']}", flush=True)
        previous = ["--previous", INSTALLED] if receipt.exists() and not force else []
        subprocess.run([sys.executable, PROJECT / "build.py", *previous, kit, archive, work], check=True)
        bundle = work / BUNDLE_NAME
        verify_edition(work, bundle, edition)
    install_edition(work, bundle, edition)


def schedule():
    agents = Path.home() / "Library/LaunchAgents"
    agents.mkdir(parents=True, exist_ok=True)
    logdir = Path.home() / "Library/Logs/WordOrigins"
    logdir.mkdir(parents=True, exist_ok=True)
    path = agents / (LABEL + ".plist")
    # Use the stable Python symlink if invoked from Homebrew.
    python = Path(sys.executable)
    brew = Path("/opt/homebrew/bin/python3")
    if brew.exists() and brew.samefile(python):
        python = brew
    job = dict(Label=LABEL, ProgramArguments=[str(python), str(PROJECT / "update.py")],
               StartCalendarInterval=dict(Day=1, Hour=10, Minute=0), Nice=10,
               StandardOutPath=str(logdir / "update.log"), StandardErrorPath=str(logdir / "update.log"))
    domain = f"gui/{os.getuid()}"
    loaded = subprocess.run(["launchctl", "print", f"{domain}/{LABEL}"], capture_output=True).returncode == 0
    contents = plistlib.dumps(job)
    if not path.exists() or path.read_bytes() != contents:
        if loaded:
            subprocess.run(["launchctl", "bootout", f"{domain}/{LABEL}"], check=True)
            loaded = False
        with tempfile.NamedTemporaryFile(dir=agents, delete=False) as out:
            out.write(contents)
        Path(out.name).replace(path)
    if not loaded:
        subprocess.run(["launchctl", "bootstrap", domain, path], check=True)
    print("Monthly update check registered for the first of the month at 10:00 local time.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--schedule", action="store_true", help="register the monthly update check")
    parser.add_argument("--force", action="store_true", help="rebuild even if this edition is installed")
    parser.add_argument("--redownload", action="store_true", help="replace the cached source from upstream")
    args = parser.parse_args()
    CACHE.mkdir(parents=True, exist_ok=True)
    with (CACHE / "update.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if args.schedule:
            schedule()
            return
        with tempfile.TemporaryDirectory(dir=CACHE, prefix="build-") as tmp:
            update(Path(tmp), args.force, args.redownload)


if __name__ == "__main__":
    main()
