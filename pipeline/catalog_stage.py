"""Stage Kaikki Wiktionary extracts into per-pack SQLite databases,
a global deterministic target index, and a data-driven citation graph.
"""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from datetime import datetime, timezone
import gzip
import hashlib
import json
from pathlib import Path
import re
import sqlite3
import sys
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from build import origin_text  # noqa: E402
from lexicon import pack  # noqa: E402

PACKS_CONFIG = Path(__file__).with_name("packs.json")


def load_pack_config(path: Path = PACKS_CONFIG) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def stable_entry_id(code: str, word: str) -> str:
    """Return a deterministic 48-bit entry ID stable across independent pack rebuilds."""
    digest = hashlib.blake2b(f"{code}\0{word}".encode("utf-8"), digest_size=6).hexdigest()
    return f"e{digest}"


def shared_entry_id(pack_id: str, word: str) -> str:
    """Return a deterministic ID for a shared multi-language headword entry within a pack."""
    digest = hashlib.blake2b(f"{pack_id}\0shared\0{word}".encode("utf-8"), digest_size=6).hexdigest()
    return f"w{digest}"


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(4 * 1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def open_jsonl(path: Path):
    if path.suffix == ".gz":
        return gzip.open(path, "rb")
    return path.open("rb")


def pack_matcher(packs: list[dict]):
    """Build fast lookup tables from (lang_code, lang_name) -> pack dict."""
    by_code: dict[str, dict] = {}
    variety_matchers: list[tuple[re.Pattern[str], dict]] = []
    for p in packs:
        for code in p["codes"]:
            if code in by_code:
                raise ValueError(f"Duplicate lang_code {code!r} in packs.json")
            by_code[code] = p
        if p.get("varietyPattern"):
            variety_matchers.append((re.compile(p["varietyPattern"]), p))

    def resolve(code: str, language: str) -> dict | None:
        if code in by_code:
            return by_code[code]
        for pattern, p in variety_matchers:
            if pattern.search(language):
                return p
        return None

    return resolve


def _create_pack_db(path: Path) -> sqlite3.Connection:
    if path.exists():
        path.unlink()
    db = sqlite3.connect(path)
    db.executescript("""
        PRAGMA journal_mode=OFF;
        PRAGMA synchronous=OFF;
        CREATE TABLE records(word TEXT, code TEXT, pos TEXT, history TEXT, links TEXT, senses TEXT);
        CREATE TABLE inflections AS SELECT * FROM records WHERE 0;
        CREATE TABLE forms(lemma TEXT, code TEXT, form TEXT);
        CREATE TABLE languages(code TEXT PRIMARY KEY, name TEXT NOT NULL) WITHOUT ROWID;
    """)
    return db


def parse_link_target(target: str) -> tuple[str, str] | None:
    page, _, section = target.partition("#")
    if not page:
        return None
    language = unquote(section.partition(":")[0]).replace("_", " ")
    word = unquote(page).replace("_", " ")
    if page.startswith("Reconstruction:") and "/" in word:
        language, word = word.removeprefix("Reconstruction:").split("/", 1)
    elif ":" in page:
        return None
    if not language or not word:
        return None
    return language, word


def stage_catalog(
    sources: list[Path],
    output_dir: Path,
    config_path: Path = PACKS_CONFIG,
    selected_pack_ids: set[str] | None = None,
) -> dict:
    """Partition Wiktionary records into per-pack SQLite staging DBs, build
    global_targets.sqlite, and compute exact directed cross-pack citation counts.
    """
    config = load_pack_config(config_path)
    packs = [p for p in config["packs"] if not selected_pack_ids or p["id"] in selected_pack_ids]
    if not packs:
        raise ValueError("No packs selected")
    resolve_pack = pack_matcher(packs)

    output_dir.mkdir(parents=True, exist_ok=True)
    staged_dir = output_dir / "staged"
    staged_dir.mkdir(exist_ok=True)

    pack_dbs: dict[str, sqlite3.Connection] = {}
    pack_languages: dict[str, dict[str, str]] = defaultdict(dict)
    primary_by_pack = {p["id"]: set(p.get("primaryCodes", ())) for p in packs}

    for p in packs:
        pack_dbs[p["id"]] = _create_pack_db(staged_dir / f"{p['id']}.sqlite")

    try:
        for src in sources:
            with open_jsonl(src) as stream:
                for line in stream:
                    line = line.strip()
                    if not line:
                        continue
                    row = json.loads(line)
                    code = row.get("lang_code")
                    language = row.get("lang", "")
                    if not code or not language:
                        continue
                    pack_def = resolve_pack(code, language)
                    if not pack_def:
                        continue
                    word = row.get("word", "")
                    if not word.strip():
                        continue

                    pid = pack_def["id"]
                    db = pack_dbs[pid]
                    primary = primary_by_pack[pid]
                    pack_languages[pid][code] = language

                    text = origin_text(row)
                    senses = row.get("senses", [])
                    bases: set[str] = set()
                    for sense in senses:
                        if not sense.get("form_of"):
                            continue
                        pages = {}
                        for label, target in sense.get("links", []):
                            page, _, section = target.partition("#")
                            if page and section.split(":")[0].replace("_", " ") == language:
                                pages[label] = unquote(page).replace("_", " ")
                        for base in sense["form_of"]:
                            label = base.get("word")
                            lemma = pages.get(label, label)
                            if lemma and lemma != word:
                                bases.add(lemma)
                    if bases:
                        db.executemany("INSERT INTO forms VALUES (?,?,?)", ((b, code, word) for b in bases))
                    if not text and code in primary:
                        continue
                    inflected = not text and bool(bases) and all(s.get("form_of") for s in senses)
                    glosses = list(dict.fromkeys(g for s in senses for g in s.get("glosses", []) if g))
                    if code in primary:
                        glosses = glosses[:1]
                    sense_pairs = []
                    if code not in primary:
                        for sense in senses:
                            if row.get("pos") == "romanization" or sense.get("alt_of") or sense.get("form_of"):
                                sense_pairs.extend(sense.get("links", ()))
                    if text or glosses:
                        table = "inflections" if inflected else "records"
                        db.execute(
                            f"INSERT INTO {table} VALUES (?,?,?,?,?,?)",
                            (
                                word,
                                code,
                                row.get("pos", ""),
                                text,
                                pack(row.get("etymology_links", [])),
                                pack([glosses, sense_pairs]),
                            ),
                        )

        # Finalize each pack's SQLite DB (retain standalone inflections, populate languages)
        active_packs: list[dict] = []
        global_path = output_dir / "global_targets.sqlite"
        if global_path.exists():
            global_path.unlink()
        gdb = sqlite3.connect(global_path)
        gdb.executescript("""
            PRAGMA journal_mode=OFF;
            PRAGMA synchronous=OFF;
            PRAGMA cache_size=-200000;
            CREATE TABLE targets(
                lang_name TEXT NOT NULL,
                word TEXT NOT NULL,
                pack_id TEXT NOT NULL,
                entry_id TEXT NOT NULL,
                code TEXT NOT NULL,
                PRIMARY KEY(lang_name, word)
            ) WITHOUT ROWID;
            CREATE TABLE form_targets(
                lang_name TEXT NOT NULL,
                form TEXT NOT NULL,
                pack_id TEXT NOT NULL,
                entry_id TEXT NOT NULL,
                PRIMARY KEY(lang_name, form)
            ) WITHOUT ROWID;
        """)

        seen_ids: dict[str, tuple[str, str]] = {}
        pack_counts: dict[str, int] = {}

        for p in packs:
            pid = p["id"]
            db = pack_dbs[pid]
            db.executescript("""
                CREATE INDEX by_word ON records(word, code);
                CREATE INDEX by_lemma ON forms(lemma, code);
                CREATE INDEX by_form ON forms(form, code);
                CREATE TEMP TABLE retained AS
                    SELECT i.* FROM inflections i WHERE
                        EXISTS (SELECT 1 FROM records r WHERE r.word=i.word AND r.code!=i.code)
                        OR NOT EXISTS (SELECT 1 FROM forms f JOIN records r
                                       ON r.word=f.lemma AND r.code=f.code
                                       WHERE f.form=i.word AND f.code=i.code);
                INSERT INTO records SELECT * FROM retained;
                DROP TABLE retained;
                DROP TABLE inflections;
            """)
            langs = pack_languages.get(pid, {})
            if langs:
                db.executemany("INSERT OR REPLACE INTO languages VALUES (?,?)", langs.items())

            # Collect distinct headwords for deterministic IDs
            word_ids: dict[tuple[str, str], str] = {}
            rows = db.execute("SELECT DISTINCT word, code FROM records ORDER BY word, code").fetchall()
            if not rows:
                db.commit()
                continue

            active_packs.append(p)
            pack_counts[pid] = len(rows)
            target_batch = []
            for word, code in rows:
                eid = stable_entry_id(code, word)
                prev = seen_ids.get(eid)
                if prev is not None and prev != (code, word):
                    raise RuntimeError(f"Deterministic ID collision {eid}: {prev} vs {(code, word)}")
                seen_ids[eid] = (code, word)
                word_ids[(code, word)] = eid
                lang_name = langs[code]
                target_batch.append((lang_name, word, pid, eid, code))
            gdb.executemany("INSERT OR REPLACE INTO targets VALUES (?,?,?,?,?)", target_batch)

            # Map unambiguous inflected forms to their lemma's target ID
            form_map: dict[tuple[str, str], str | None] = {}
            for lemma, code, form in db.execute("SELECT lemma, code, form FROM forms ORDER BY lemma, code"):
                eid = word_ids.get((code, lemma))
                if eid is not None and (code, form) not in word_ids:
                    key = (langs[code], form)
                    earlier = form_map.setdefault(key, eid)
                    if earlier != eid:
                        form_map[key] = None
            form_batch = [(lang_name, form, pid, eid) for (lang_name, form), eid in form_map.items() if eid]
            gdb.executemany("INSERT OR REPLACE INTO form_targets VALUES (?,?,?,?)", form_batch)
            db.commit()

        gdb.commit()

        # Pass 2: compute exact directed cross-pack citation counts from etymology_links
        # Map language display names -> pack_id for fallback when a specific word isn't present
        lang_name_to_pack: dict[str, str] = {}
        for lang_name, pid in gdb.execute("SELECT DISTINCT lang_name, pack_id FROM targets"):
            lang_name_to_pack[lang_name] = pid

        citations: dict[str, Counter[str]] = defaultdict(Counter)
        for p in active_packs:
            pid = p["id"]
            db = pack_dbs[pid]
            current_word = None
            seen_for_word: set[tuple[str, str]] = set()
            for word, code, links_json in db.execute(
                "SELECT word, code, links FROM records WHERE links != '[]' ORDER BY word, code"
            ):
                if word != current_word:
                    current_word = word
                    seen_for_word.clear()
                for _, target in json.loads(links_json):
                    parsed = parse_link_target(target)
                    if not parsed:
                        continue
                    lang_name, target_word = parsed
                    row = gdb.execute(
                        "SELECT pack_id FROM targets WHERE lang_name=? AND word=?",
                        (lang_name, target_word),
                    ).fetchone()
                    if row is None:
                        row = gdb.execute(
                            "SELECT pack_id FROM form_targets WHERE lang_name=? AND form=?",
                            (lang_name, target_word),
                        ).fetchone()
                    target_pack = row[0] if row else lang_name_to_pack.get(lang_name)
                    if target_pack and target_pack != pid:
                        # Count unique cited target terms per headword so repeated POS rows don't skew counts
                        dedup_key = (target_pack, target_word)
                        if dedup_key not in seen_for_word:
                            seen_for_word.add(dedup_key)
                            citations[pid][target_pack] += 1

        gdb.close()

        citation_graph = {
            pid: [{"packId": target_pid, "linkCount": count} for target_pid, count in counter.most_common()]
            for pid, counter in sorted(citations.items())
        }
        (output_dir / "citation_graph.json").write_text(
            json.dumps(citation_graph, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )

        source_modified = max(
            datetime.fromtimestamp(s.stat().st_mtime, timezone.utc) for s in sources
        ).isoformat()
        source_sha = (
            sha256_file(sources[0])
            if len(sources) == 1
            else hashlib.sha256(",".join(sha256_file(s) for s in sources).encode()).hexdigest()
        )
        summary = {
            "sourceModified": source_modified,
            "sourceSha256": source_sha,
            "activePacks": [p["id"] for p in active_packs],
            "headwordCounts": pack_counts,
        }
        (output_dir / "stage_summary.json").write_text(
            json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
        return summary
    finally:
        for db in pack_dbs.values():
            db.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sources", nargs="+", type=Path, help="Kaikki JSONL or JSONL.GZ extract(s)")
    parser.add_argument("--output", required=True, type=Path, help="Output staging directory")
    parser.add_argument("--config", type=Path, default=PACKS_CONFIG, help="Path to packs.json")
    parser.add_argument("--packs", help="Comma-separated pack IDs to stage (default: all)")
    args = parser.parse_args()

    selected = {p.strip() for p in args.packs.split(",") if p.strip()} if args.packs else None
    summary = stage_catalog(args.sources, args.output, args.config, selected)
    print(f"Staged {len(summary['activePacks'])} packs: {', '.join(summary['activePacks'])}")
    for pid, count in sorted(summary["headwordCounts"].items()):
        print(f"  {pid}: {count:,} headwords")


if __name__ == "__main__":
    main()
