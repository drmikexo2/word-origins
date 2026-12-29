"""Compile a single Word Origins Smart Language Pack into a native .dictionary
bundle with companion search.sqlite index, edition.json receipt, and LZFSE .aar archive.
"""

from __future__ import annotations

import argparse
from collections import defaultdict
from datetime import datetime, timezone
from io import StringIO
from itertools import groupby
import json
import os
from pathlib import Path
import plistlib
import shutil
import sqlite3
import struct
import subprocess
import sys
import tempfile
import unicodedata
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from build import (  # noqa: E402
    PARTS,
    format_paragraph,
    index_title,
    record_history,
    wiki_url,
    write_language,
    xml,
)
from pipeline.catalog_stage import (  # noqa: E402
    PACKS_CONFIG,
    load_pack_config,
    parse_link_target,
    sha256_file,
    shared_entry_id,
    stable_entry_id,
)


def fold_key(text: str) -> str:
    """Diacritic-stripped, case-folded lookup key matching SearchIndexReader.swift."""
    nfd = unicodedata.normalize("NFD", text.lower())
    return "".join(ch for ch in nfd if unicodedata.category(ch) != "Mn")


class GlobalTargetResolver:
    """Resolves Wiktionary link targets across all packs in the catalog."""

    def __init__(self, global_db_path: Path, bundle_id_prefix: str):
        self.db = sqlite3.connect(f"file:{global_db_path}?mode=ro", uri=True)
        self.bundle_id_prefix = bundle_id_prefix

    def close(self):
        self.db.close()

    def resolve(self, language: str, word: str) -> tuple[str, str] | None:
        row = self.db.execute(
            "SELECT pack_id, entry_id FROM targets WHERE lang_name=? AND word=?",
            (language, word),
        ).fetchone()
        if row is None:
            row = self.db.execute(
                "SELECT pack_id, entry_id FROM form_targets WHERE lang_name=? AND form=?",
                (language, word),
            ).fetchone()
        return (row[0], row[1]) if row else None

    def bundle_id(self, pack_id: str) -> str:
        return f"{self.bundle_id_prefix}.{pack_id}"


def resolve_term_links(pairs, resolver: GlobalTargetResolver):
    """Map displayed terms -> (href, title_hint) using deterministic cross-pack references."""
    links: dict[str, set[tuple[str, str]]] = defaultdict(set)
    for label, target in pairs:
        page, _, section = target.partition("#")
        if not label or not page:
            continue
        parsed = parse_link_target(target)
        if parsed is None:
            continue
        language, word = parsed
        resolved = resolver.resolve(language, word)
        if resolved is not None:
            target_pack, entry_id = resolved
            href = f"x-dictionary:r:{entry_id}:{resolver.bundle_id(target_pack)}"
            hint = f"{language}: {word}"
        else:
            href = wiki_url(unquote(page), unquote(section))
            hint = f"{language}: {word} (Wiktionary)"
        links[label].add((href, hint))

    return {
        label: next(iter(items))[0] if len(items) == 1 else None
        for label, items in links.items()
    }


def record_history_with_links(row, text, histories, layouts, resolver: GlobalTargetResolver):
    if text not in histories:
        from build import History, render_history

        gloss = next((g for sense in row.get("senses", []) for g in sense.get("glosses", []) if g), "")
        terms = resolve_term_links(row.get("etymology_links", ()), resolver)
        histories[text] = History(gloss, render_history(text, terms, layouts))
    pos = row.get("pos", "")
    part = PARTS.get(pos, pos.replace("_", " "))
    if part and part not in histories[text].parts:
        histories[text].parts.append(part)


def write_pack_entries(
    output,
    db: sqlite3.Connection,
    pack_def: dict,
    languages: dict[str, str],
    resolver: GlobalTargetResolver,
    layouts: dict,
):
    """Write Source.xml entries for one Smart Language Pack and return index metadata
    for constructing search.sqlite plus a pre-rendered sample entry preview.
    """
    db.create_function("capitalized", 1, lambda w: int(w != w.lower()), deterministic=True)
    db.execute("CREATE INDEX IF NOT EXISTS render_order ON records(capitalized(word),word)")
    records = db.execute("SELECT word, code, pos, history, links, senses FROM records ORDER BY capitalized(word),word,rowid")

    pack_id = pack_def["id"]
    primary = set(pack_def.get("primaryCodes", ()))
    code_order = {c: i for i, c in enumerate(pack_def["codes"])}
    sample_targets = set(pack_def.get("sampleWords", ()))

    # Track entries and inflected forms to write into search.sqlite after DDK produces Body.data offsets
    entry_meta: list[tuple[str, str, str, str, int]] = []  # (entry_id, headword, lang_code, lang_name, is_shared)
    form_meta: list[tuple[str, str]] = []  # (form, entry_id)
    samples: dict[str, dict] = {}
    headword_count = 0

    for word, rows in groupby(records, key=lambda r: r[0]):
        sections = defaultdict(dict)
        definitions = defaultdict(lambda: defaultdict(lambda: defaultdict(dict)))
        for _, code, pos, history, pairs, senses in rows:
            glosses, sense_pairs = json.loads(senses)
            links = json.loads(pairs)
            row = dict(pos=pos, etymology_links=links, senses=[dict(glosses=glosses)])
            record_history_with_links(row, history, sections[code], layouts.get(code, {}).get(word), resolver)
            if code not in primary:
                gloss_links = resolve_term_links(sense_pairs, resolver)
                for gloss in glosses:
                    definitions[code][history][PARTS.get(pos, pos.replace("_", " "))][
                        format_paragraph(gloss, gloss_links)
                    ] = None

        codes = sorted(sections, key=lambda c: (code_order.get(c, len(code_order)), c))
        entry_ids = {c: stable_entry_id(c, word) for c in codes}
        headword_count += len(codes)

        shared = len(codes) > 1
        title = xml(index_title(word))
        top_id = shared_entry_id(pack_id, word) if shared else entry_ids[codes[0]]

        output.write(f'<d:entry id="{top_id}" d:title="{title}">\n<d:index d:value="{xml(word)}" d:title="{title}"/>\n')

        forms = {
            f
            for c, f in db.execute("SELECT code, form FROM forms WHERE lemma=?", (word,))
            if c in entry_ids
        }
        if any(c.endswith("-pro") for c in codes):
            forms.add("*" + word)
        lower = word.lower()
        if lower != word and forms:
            lower_codes = {
                c for (c,) in db.execute("SELECT DISTINCT code FROM records WHERE word=?", (lower,))
            }
            lower_forms = {
                f.lower()
                for c, f in db.execute("SELECT code, form FROM forms WHERE lemma=?", (lower,))
                if c in lower_codes
            }
            forms = {f for f in forms if f.lower() not in lower_forms}

        for form in sorted(forms):
            output.write(f'<d:index d:value="{xml(form)}" d:title="{title}" d:priority="2"/>\n')
            form_meta.append((form, top_id))

        bodies = {}
        for c in codes:
            buf = StringIO()
            write_language(buf, word, c, sections[c], languages[c], definitions[c])
            bodies[c] = buf.getvalue()
            output.write(bodies[c])
        output.write("</d:entry>\n")

        primary_code = codes[0]
        entry_meta.append((top_id, word, primary_code, languages[primary_code], int(shared)))

        if word in sample_targets and word not in samples:
            samples[word] = {
                "word": word,
                "language": languages[primary_code],
                "html": bodies[primary_code],
            }

        if shared:
            for c in codes:
                qualified_word = f"{word} ({languages[c]})"
                qualified = xml(index_title(qualified_word))
                eid = entry_ids[c]
                output.write(
                    f'<d:entry id="{eid}" d:title="{qualified}">\n'
                    f'<d:index d:value="{xml(qualified_word)}" d:title="{qualified}"/>\n'
                    f"{bodies[c]}</d:entry>\n"
                )
                entry_meta.append((eid, word, c, languages[c], 0))

    # Pick the highest-priority configured sample word that existed in the extract
    chosen_sample = None
    for candidate in pack_def.get("sampleWords", ()):
        if candidate in samples:
            chosen_sample = samples[candidate]
            break
    if chosen_sample is None and samples:
        chosen_sample = next(iter(samples.values()))

    return entry_meta, form_meta, headword_count, chosen_sample


def build_search_sqlite(
    dest_path: Path,
    entry_meta: list[tuple[str, str, str, str, int]],
    form_meta: list[tuple[str, str]],
    entry_body_map: dict[str, int],
    body_data_path: Path,
    pack_id: str,
    bundle_id: str,
):
    """Build compact search.sqlite pointing directly into Body.data records."""
    if dest_path.exists():
        dest_path.unlink()

    with body_data_path.open("rb") as bf:
        # Read 4-byte record size in ascending offset order for fast sequential IO
        offset_sizes: dict[int, int] = {}
        for offset in sorted(set(entry_body_map.values())):
            bf.seek(64 + offset)
            (size,) = struct.unpack("<I", bf.read(4))
            offset_sizes[offset] = size + 4

    db = sqlite3.connect(dest_path)
    db.executescript("""
        PRAGMA journal_mode=OFF;
        PRAGMA synchronous=OFF;
        PRAGMA page_size=4096;
        CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            headword TEXT NOT NULL,
            fold TEXT NOT NULL,
            lang_code TEXT NOT NULL,
            lang_name TEXT NOT NULL,
            is_shared INTEGER NOT NULL,
            body_offset INTEGER NOT NULL,
            body_size INTEGER NOT NULL
        ) WITHOUT ROWID;
        CREATE TABLE forms (
            fold TEXT NOT NULL,
            form TEXT NOT NULL,
            entry_id TEXT NOT NULL
        );
        CREATE TABLE meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        ) WITHOUT ROWID;
    """)

    entry_rows = []
    for eid, headword, code, lang_name, is_shared in entry_meta:
        offset = entry_body_map.get(eid)
        if offset is None:
            continue
        entry_rows.append((eid, headword, fold_key(headword), code, lang_name, is_shared, offset, offset_sizes[offset]))

    db.executemany("INSERT OR REPLACE INTO entries VALUES (?,?,?,?,?,?,?,?)", entry_rows)
    form_rows = [(fold_key(form), form, eid) for form, eid in form_meta if eid in entry_body_map]
    db.executemany("INSERT INTO forms VALUES (?,?,?)", form_rows)
    db.executemany(
        "INSERT INTO meta VALUES (?,?)",
        [
            ("schemaVersion", "1"),
            ("packId", pack_id),
            ("bundleId", bundle_id),
        ],
    )
    db.executescript("""
        CREATE INDEX idx_entries_fold ON entries(fold, is_shared DESC);
        CREATE INDEX idx_forms_fold ON forms(fold);
        ANALYZE;
    """)
    db.commit()
    db.close()


def directory_size_bytes(path: Path) -> int:
    total = 0
    for root, _, files in os.walk(path):
        for name in files:
            total += (Path(root) / name).stat().st_size
    return total


def compile_pack_bundle(kit: Path, work: Path, title: str):
    """Compile a pack with Apple's DDK, preserving all reference IDs for cross-pack links."""
    command = [
        str(kit.resolve() / "bin/build_dict.sh"),
        "-v", "10.11",
        "-c", "1",
        title,
        "Source.xml",
        "Style.css",
        "Info.plist",
    ]
    env = dict(os.environ, preserve_unused_ref_id_in_reference_index="1")
    duplicates = 0
    with subprocess.Popen(
        command, cwd=work, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace"
    ) as proc:
        assert proc.stdout is not None
        for line in proc.stdout:
            if "Duplicate index. Skipped [" in line:
                duplicates += 1
            else:
                print(line, end="", flush=True)
        if proc.wait():
            raise subprocess.CalledProcessError(proc.returncode, command)
    print(f"Compiler merged {duplicates:,} duplicate index keys.", flush=True)


def verify_pack_bundle(work: Path, bundle: Path, sample_word: str | None, expected_bundle_id: str):
    """Validate plist, non-empty resources, and Dictionary Services lookup."""
    with (bundle / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if info.get("CFBundleIdentifier") != expected_bundle_id:
        raise ValueError(f"Unexpected CFBundleIdentifier: {info.get('CFBundleIdentifier')}")
    resources = bundle / "Contents/Resources"
    for req in ("Body.data", "KeyText.index", "KeyText.data", "EntryID.index", "EntryID.data", "DefaultStyle.css", "search.sqlite", "edition.json"):
        if not (resources / req).stat().st_size:
            raise ValueError(f"Missing or empty resource {req} in {bundle}")

    if sample_word:
        verifier = work / "verify"
        subprocess.run(
            [
                "xcrun", "clang", "-fobjc-arc", "-framework", "Foundation", "-framework", "CoreServices",
                str(ROOT / "verify.m"), "-o", str(verifier),
            ],
            check=True,
        )
        out = subprocess.check_output([str(verifier), str(bundle), sample_word], text=True)
        if not out.strip():
            raise RuntimeError(f"Dictionary Services lookup returned empty for {sample_word!r} in {bundle.name}")


def build_pack(
    pack_id: str,
    staged_dir: Path,
    kit: Path,
    output_dir: Path,
    config_path: Path = PACKS_CONFIG,
    edition_id: str | None = None,
    keep_bundle: bool = False,
) -> dict:
    """Build one pack (.dictionary + search.sqlite + .aar archive + receipt JSON)."""
    config = load_pack_config(config_path)
    pack_def = next((p for p in config["packs"] if p["id"] == pack_id), None)
    if not pack_def:
        raise ValueError(f"Unknown pack ID: {pack_id}")

    stage_summary = json.loads((staged_dir / "stage_summary.json").read_text(encoding="utf-8"))
    pack_db_path = staged_dir / "staged" / f"{pack_id}.sqlite"
    global_db_path = staged_dir / "global_targets.sqlite"
    if not pack_db_path.exists():
        raise FileNotFoundError(f"Missing staged pack database: {pack_db_path}")

    bundle_id = f"{config['bundleIdPrefix']}.{pack_id}"
    title = f"Word Origins — {pack_def['name']}"
    bundle_name = f"{title}.dictionary"
    edition = edition_id or stage_summary["sourceModified"][:10]

    output_dir.mkdir(parents=True, exist_ok=True)
    layouts = json.loads((ROOT / "note-layouts.json").read_text(encoding="utf-8"))

    with tempfile.TemporaryDirectory(dir=output_dir, prefix=f"build-{pack_id}-") as tmp:
        work = Path(tmp)
        db = sqlite3.connect(pack_db_path)
        languages = dict(db.execute("SELECT code, name FROM languages").fetchall())
        if not languages:
            raise ValueError(f"Staged pack {pack_id} has no languages")

        resolver = GlobalTargetResolver(global_db_path, config["bundleIdPrefix"])
        try:
            with (work / "Source.xml").open("w", encoding="utf-8") as out:
                out.write(
                    '<d:dictionary xmlns="http://www.w3.org/1999/xhtml" '
                    'xmlns:d="http://www.apple.com/DTDs/DictionaryService-1.0.rng">\n'
                )
                entry_meta, form_meta, headword_count, sample = write_pack_entries(
                    out, db, pack_def, languages, resolver, layouts
                )
                out.write("</d:dictionary>\n")
        finally:
            resolver.close()
            db.close()

        info = dict(
            CFBundleIdentifier=bundle_id,
            CFBundleName=title,
            CFBundleDisplayName=title,
            CFBundleShortVersionString=edition,
            DCSDictionaryUseSystemAppearance=True,
            CFBundleDevelopmentRegion="English",
            DCSDictionaryManufacturerName="Wiktionary contributors via Kaikki.org",
            DCSDictionaryCopyright=(
                f"{config['attribution']} {config['licenseName']} · {config['licenseUrl']}"
            ),
            DCSDictionaryLanguages=[
                dict(DCSDictionaryIndexLanguage=code, DCSDictionaryDescriptionLanguage="en")
                for code in sorted(languages)
            ],
        )
        (work / "Info.plist").write_bytes(plistlib.dumps(info))
        (work / "Style.css").write_bytes((ROOT / "WordOrigins.css").read_bytes())

        compile_pack_bundle(kit, work, title)

        bundle = work / "objects" / bundle_name
        entry_body_map = {
            eid: int(offset)
            for line in (work / "objects/entry_body_list.txt").read_text(encoding="utf-8").splitlines()
            if line.strip()
            for eid, offset in [line.split()]
        }

        resources = bundle / "Contents/Resources"
        build_search_sqlite(
            resources / "search.sqlite",
            entry_meta,
            form_meta,
            entry_body_map,
            resources / "Body.data",
            pack_id,
            bundle_id,
        )

        receipt_in_bundle = {
            "packId": pack_id,
            "bundleId": bundle_id,
            "bundleName": bundle_name,
            "edition": edition,
            "sourceModified": stage_summary["sourceModified"],
            "sourceSha256": stage_summary["sourceSha256"],
            "builtAt": datetime.now(timezone.utc).isoformat(),
            "headwordCount": headword_count,
            "includedLanguages": [languages[c] for c in sorted(languages)],
        }
        (resources / "edition.json").write_text(
            json.dumps(receipt_in_bundle, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )

        sample_word = sample["word"] if sample else None
        if sample_word is None:
            sample_word = next(
                (w for _, w, _, _, _ in entry_meta if len(w) >= 2 and all(ch.isalpha() for ch in w)),
                entry_meta[0][1] if entry_meta else None,
            )
        verify_pack_bundle(work, bundle, sample_word, bundle_id)

        uncompressed_bytes = directory_size_bytes(bundle)
        archive_name = f"word-origins-{pack_id}.aar"
        archive_path = output_dir / archive_name
        if archive_path.exists():
            archive_path.unlink()

        subprocess.run(
            [
                "/usr/bin/aa", "archive",
                "-d", str(bundle.parent),
                "-subdir", bundle.name,
                "-o", str(archive_path),
                "-a", "lzfse",
            ],
            check=True,
        )

        archive_sha = sha256_file(archive_path)
        archive_bytes = archive_path.stat().st_size

        if keep_bundle:
            dest_bundle = output_dir / bundle_name
            if dest_bundle.exists():
                shutil.rmtree(dest_bundle)
            shutil.copytree(bundle, dest_bundle)

        build_receipt = {
            **receipt_in_bundle,
            "archiveName": archive_name,
            "archiveSha256": archive_sha,
            "downloadBytes": archive_bytes,
            "installedBytes": uncompressed_bytes,
            "sample": sample,
        }
        (output_dir / f"{pack_id}.receipt.json").write_text(
            json.dumps(build_receipt, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
        return build_receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pack_id", help="Pack ID from packs.json (e.g. en, ja, zh, la)")
    parser.add_argument("--staged", required=True, type=Path, help="Directory created by catalog_stage.py")
    parser.add_argument("--kit", required=True, type=Path, help="Path to Apple Dictionary Development Kit")
    parser.add_argument("--output", required=True, type=Path, help="Output directory for .aar and receipt")
    parser.add_argument("--config", type=Path, default=PACKS_CONFIG, help="Path to packs.json")
    parser.add_argument("--edition", help="Edition identifier (default: source date YYYY-MM-DD)")
    parser.add_argument("--keep-bundle", action="store_true", help="Also copy unpacked .dictionary to output")
    args = parser.parse_args()

    receipt = build_pack(
        args.pack_id, args.staged, args.kit, args.output, args.config, args.edition, args.keep_bundle
    )
    print(
        f"Built {receipt['bundleName']}: {receipt['headwordCount']:,} headwords, "
        f"{receipt['downloadBytes'] / (1024 * 1024):.2f} MiB compressed"
    )


if __name__ == "__main__":
    main()
