"""Reuse compiled Word Origins records when updating a per-entry-compressed DDK bundle."""

import hashlib
from contextlib import closing
from html import unescape
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import sqlite3
import struct
import subprocess
import sys
import zlib


BODY = Path("Contents/Resources/Body.data")
ID = re.compile(rb' id="([ew][0-9]+)" d:title="([^"]*)"')
HEAD = re.compile(rb'<b class="headword">([^<]*)</b> <span class="language">([^<]+)</span>')


def clone(source, destination):
    """APFS copies share existing blocks. Other volumes use a normal copy."""
    result = subprocess.run(["/bin/cp", "-c", source, destination], capture_output=True)
    if result.returncode:
        shutil.copyfile(source, destination)


def catalog(previous, work):
    """Read the existing heap once. All writes, including native appends, go to work."""
    with (previous / "Contents/Info.plist").open("rb") as f:
        info = plistlib.load(f)
    if info.get("CFBundleIdentifier") != "local.dictionary.WordOrigins":
        raise ValueError("Unexpected baseline dictionary")
    if not any(i.get("HeapDataCompressionType") == 1 and i.get("IDXIndexPath") == "Body.data"
               for i in info.get("IDXDictionaryIndexes", [])):
        print("Preparing a clean build to migrate the previous body format.", flush=True)
        return None
    filename = work / "previous.sqlite"
    heap = work / "previous.data"
    clone(previous / BODY, heap)
    with closing(sqlite3.connect(filename)) as db, db, heap.open("rb") as f:
        db.executescript("""
            PRAGMA journal_mode=OFF;
            PRAGMA synchronous=OFF;
            CREATE TABLE bodies(id TEXT PRIMARY KEY, address INTEGER, digest BLOB, bytes INTEGER) WITHOUT ROWID;
            CREATE TABLE words(language TEXT, word TEXT, number INTEGER, PRIMARY KEY(language,word)) WITHOUT ROWID;
        """)
        # In the pinned kit's compression mode 1, a body ID is its byte
        # offset relative to the 64-byte file header. The DDK writes all records.
        f.seek(64)
        end = 64 + int.from_bytes(f.read(4), "little")
        if not 96 <= end <= heap.stat().st_size:
            raise ValueError("Invalid baseline body length")
        f.seek(96)
        while f.tell() < end:
            offset = f.tell()
            size, inner, length = struct.unpack("<III", f.read(12))
            if size != inner + 4 or size < 8 or offset + 4 + size > end:
                raise ValueError(f"Invalid baseline record at {offset}")
            body = zlib.decompress(f.read(size - 8))
            match = ID.search(body, 0, body.find(b">") + 1)
            if len(body) != length or not match:
                raise ValueError(f"Invalid Word Origins entry at {offset}")
            entry = match[1].decode()
            # A later copy of an ID supersedes its earlier body.
            db.execute("INSERT OR REPLACE INTO bodies VALUES (?,?,?,?)",
                       (entry, offset - 64, hashlib.sha256(body).digest(), size + 4))
            if entry.startswith("e"):
                heading = HEAD.search(body)
                if not heading:
                    raise ValueError(f"Missing language heading in {entry}")
                word, language = (unescape(v.decode()) for v in heading.groups())
                if language.startswith("Proto-") and word.startswith("*"):
                    title = unescape(match[2].decode())
                    if not title.startswith("*"):
                        word = word[1:]
                db.execute("INSERT OR REPLACE INTO words VALUES (?,?,?)", (language, word, int(entry[1:])))
    return filename


def kit_with_incremental_writer(kit, work):
    """Use the pinned build script and index tools with a word-aware body writer."""
    local = work / "incremental-kit"
    local.mkdir()
    for tool in (kit / "bin").iterdir():
        if tool.name != "add_body_record":
            (local / tool.name).symlink_to(tool.resolve())
    writer = local / "add_body_record"
    command = [sys.executable, Path(__file__).resolve(), (kit / "bin/add_body_record").resolve()]
    writer.write_text("#!/bin/sh\nexec " + " ".join(shlex.quote(str(arg)) for arg in command) + ' "$@"\n')
    writer.chmod(0o755)
    return local


def write_changes(native, package, name, offsets, source):
    """Produce the DDK's entry-ID/body-ID list, reusing exact matches from the clone."""
    work = Path.cwd()
    heap = work / "previous.data"
    pending = work / "changed.offsets"
    reused = 0
    live_bytes = 0
    changed_bytes = 0
    changed = 0
    matches = work / "reused.ids"
    with closing(sqlite3.connect(work / "previous.sqlite")) as db, source.open("rb") as bodies, \
            offsets.open() as rows, pending.open("w") as out, matches.open("w") as ids:
        for row in rows:
            entry, start, count = row.split()
            if bodies.tell() != int(start):
                raise ValueError(f"Noncontiguous source record {entry}")
            body = bodies.read(int(count))
            if len(body) != int(count):
                raise ValueError(f"Truncated source record {entry}")
            old = db.execute("SELECT address,digest,bytes FROM bodies WHERE id=?", (entry,)).fetchone()
            if old and old[1] == hashlib.sha256(body).digest():
                print(f"{entry}\t{old[0]}", file=ids)
                reused += 1
                live_bytes += old[2]
            else:
                changed += 1
                changed_bytes += len(body)
                out.write(row)
    # Index files are always created afresh. Superseded or deleted entries in
    # the heap become unreachable. Compact before wasted space or 32-bit offsets
    # can grow too large. Recreate the ID list as well when compacting.
    size = heap.stat().st_size
    if size - live_bytes > max(128 << 20, size // 3) or size + changed_bytes >= (1 << 32) - (32 << 20):
        print("Compacting the dictionary body.", file=sys.stderr)
        subprocess.run([native, package, name, offsets, source], check=True)
        return
    heap.replace(package / BODY)
    with matches.open("rb") as ids:
        shutil.copyfileobj(ids, sys.stdout.buffer)
    sys.stdout.buffer.flush()
    if changed:
        subprocess.run([native, package, name, pending, source], check=True)
    print(f"Reused {reused:,} compiled entries. Appended {changed:,} new or changed entries.",
          file=sys.stderr)


if __name__ == "__main__":
    native, package, name, offsets, source = sys.argv[1:]
    write_changes(native, Path(package), name, Path(offsets), Path(source))
