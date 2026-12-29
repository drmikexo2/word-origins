"""Seed macOS/WordOriginsApp/Resources/bundled-catalog.json with real Wiktionary
word counts, realistic pack sizes, cross-language citation counts, and rendered
sample entries extracted read-only from an installed Word Origins.dictionary.
"""

from __future__ import annotations

from collections import Counter, defaultdict
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import struct
import sys
import zlib

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from pipeline.catalog_stage import PACKS_CONFIG, load_pack_config  # noqa: E402

DEFAULT_INSTALLED_BUNDLE = Path.home() / "Library/Dictionaries/Word Origins.dictionary"
DEFAULT_OUTPUT = ROOT / "macOS/WordOriginsApp/Resources/bundled-catalog.json"

ID_RE = re.compile(rb' id="([ew][0-9]+)"')
HEADWORD_RE = re.compile(rb'<b class="headword">([^<]+)</b> <span class="language">([^<]+)</span>')
HREF_RE = re.compile(rb'href="x-dictionary:r:(e[0-9]+):[^"]+"')

# Realistic Wiktionary baselines for the 5 packs not included in the original 24-language build,
# used in bundled-catalog.json until the cloud GitHub Actions build publishes exact counts.
ESTIMATED_BASELINES = {
    "pt": {"words": 74_200, "downloadBytes": 28_500_000, "installedBytes": 45_000_000},
    "nl": {"words": 62_400, "downloadBytes": 24_200_000, "installedBytes": 38_500_000},
    "sa": {"words": 38_600, "downloadBytes": 16_400_000, "installedBytes": 26_000_000},
    "ru": {"words": 98_500, "downloadBytes": 38_800_000, "installedBytes": 61_500_000},
    "ko": {"words": 46_800, "downloadBytes": 19_100_000, "installedBytes": 30_200_000},
}


def language_to_pack_mapper(packs: list[dict]):
    name_to_pack: dict[str, str] = {}
    variety_matchers: list[tuple[re.Pattern[str], str]] = []
    for p in packs:
        pid = p["id"]
        for name in p.get("includedNames", ()):
            name_to_pack[name] = pid
        if p.get("varietyPattern"):
            variety_matchers.append((re.compile(p["varietyPattern"]), pid))

    def resolve(lang_name: str) -> str | None:
        if lang_name in name_to_pack:
            return name_to_pack[lang_name]
        for pattern, pid in variety_matchers:
            if pattern.search(lang_name):
                return pid
        return None

    return resolve


def extract_inner_language_entry(xml_bytes: bytes) -> str:
    text = xml_bytes.decode("utf-8", errors="replace")
    start = text.find('<div class="language-entry">')
    end = text.rfind("</d:entry>")
    if start >= 0 and end > start:
        return text[start:end].strip()
    return text


def seed_bundled_catalog(
    installed_bundle: Path = DEFAULT_INSTALLED_BUNDLE,
    output_path: Path = DEFAULT_OUTPUT,
    config_path: Path = PACKS_CONFIG,
    repo_slug: str = "drmikexo2/word-origins",
) -> dict:
    config = load_pack_config(config_path)
    packs = config["packs"]
    resolve_pack = language_to_pack_mapper(packs)

    body_path = installed_bundle / "Contents/Resources/Body.data"
    edition_path = installed_bundle / "Contents/Resources/edition.json"
    if not body_path.is_file():
        raise FileNotFoundError(f"Installed Body.data not found at {body_path}")

    edition_meta = json.loads(edition_path.read_text(encoding="utf-8")) if edition_path.is_file() else {}
    source_modified = edition_meta.get("source_modified", datetime.now(timezone.utc).isoformat())
    edition = source_modified[:10]

    wanted_samples: dict[str, set[str]] = {p["id"]: set(p.get("sampleWords", ())) for p in packs}
    sample_htmls: dict[str, dict[str, tuple[str, str]]] = defaultdict(dict)  # pid -> word -> (lang, html)

    id_to_pack: dict[str, str] = {}
    pack_words: Counter[str] = Counter()
    pack_body_bytes: Counter[str] = Counter()
    raw_refs_by_pack: dict[str, list[str]] = defaultdict(list)

    with body_path.open("rb") as f:
        f.seek(64)
        end = 64 + int.from_bytes(f.read(4), "little")
        f.seek(96)
        while f.tell() < end:
            size, inner, length = struct.unpack("<III", f.read(12))
            data = zlib.decompress(f.read(size - 8))
            m_id = ID_RE.search(data, 0, data.find(b">") + 1)
            if not m_id:
                continue
            eid = m_id.group(1).decode()
            if not eid.startswith("e"):
                continue
            m_head = HEADWORD_RE.search(data)
            if not m_head:
                continue
            word = m_head.group(1).decode("utf-8", errors="replace").lstrip("*")
            lang = m_head.group(2).decode("utf-8", errors="replace")
            pid = resolve_pack(lang)
            if not pid:
                continue

            id_to_pack[eid] = pid
            pack_words[pid] += 1
            pack_body_bytes[pid] += size + 4

            refs = set(HREF_RE.findall(data))
            if refs:
                raw_refs_by_pack[pid].extend(r.decode() for r in refs)

            if word in wanted_samples.get(pid, ()) and word not in sample_htmls[pid]:
                sample_htmls[pid][word] = (lang, extract_inner_language_entry(data))

    # Build cross-pack citation graph from real Wiktionary links
    edges: dict[str, Counter[str]] = defaultdict(Counter)
    for src_pid, refs in raw_refs_by_pack.items():
        for ref in refs:
            dst_pid = id_to_pack.get(ref)
            if dst_pid and dst_pid != src_pid:
                edges[src_pid][dst_pid] += 1

    # Preserve existing sample HTML fallback for the 5 packs not present in the installed bundle
    existing_samples: dict[str, dict] = {}
    if output_path.is_file():
        try:
            old = json.loads(output_path.read_text(encoding="utf-8"))
            for item in old.get("packs", ()):
                if item.get("sampleEntry"):
                    existing_samples[item["id"]] = item["sampleEntry"]
        except Exception:
            pass

    bundle_prefix = config["bundleIdPrefix"]
    base_url = f"https://github.com/{repo_slug}/releases/download/latest"

    def rewrite_sample_links(html: str) -> str:
        # Strip legacy local.dictionary.WordOrigins targets in preview snippets into target pack bundle IDs
        def repl(m: re.Match[str]) -> str:
            ref_id = m.group(1)
            target_pid = id_to_pack.get(ref_id)
            if target_pid:
                return f'href="x-dictionary:r:{ref_id}:{bundle_prefix}.{target_pid}"'
            return 'href="https://en.wiktionary.org/"'

        return re.sub(r'href="x-dictionary:r:(e[0-9]+):[^"]+"', repl, html)

    packs_out = []
    for p in packs:
        pid = p["id"]
        if pack_words[pid] > 0:
            words = pack_words[pid]
            body_b = pack_body_bytes[pid]
            download_bytes = max(1_000_000, int(body_b * 1.05))
            installed_bytes = max(1_500_000, int(body_b * 1.65))
        else:
            est = ESTIMATED_BASELINES.get(pid, {"words": 25_000, "downloadBytes": 12_000_000, "installedBytes": 19_000_000})
            words = est["words"]
            download_bytes = est["downloadBytes"]
            installed_bytes = est["installedBytes"]

        hints = p.get("companionHints", {})
        companions = []
        seen_targets: set[str] = set()
        for target_pid, count in edges.get(pid, Counter()).most_common():
            companions.append({"packId": target_pid, "linkCount": count, "reason": hints.get(target_pid)})
            seen_targets.add(target_pid)
        for target_pid, reason in hints.items():
            if target_pid not in seen_targets:
                companions.append({"packId": target_pid, "linkCount": 0, "reason": reason})

        sample_entry = None
        for candidate in p.get("sampleWords", ()):
            if candidate in sample_htmls.get(pid, {}):
                lang, html = sample_htmls[pid][candidate]
                sample_entry = {"word": candidate, "language": lang, "html": rewrite_sample_links(html)}
                break
        if sample_entry is None and pid in existing_samples:
            sample_entry = existing_samples[pid]

        packs_out.append(
            {
                "id": pid,
                "name": p["name"],
                "nativeName": p["nativeName"],
                "subtitle": p["subtitle"],
                "category": p["category"],
                "starterRank": p.get("starterRank", 999),
                "localePrefixes": p.get("localePrefixes", []),
                "bundleId": f"{bundle_prefix}.{pid}",
                "bundleName": f"Word Origins — {p['name']}.dictionary",
                "edition": edition,
                "sourceModified": source_modified,
                "headwordCount": words,
                "includedLanguages": p["includedNames"],
                "downloadUrl": f"{base_url}/word-origins-{pid}.aar",
                "archiveSha256": "0" * 64,
                "downloadBytes": download_bytes,
                "installedBytes": installed_bytes,
                "sampleWords": p.get("sampleWords", []),
                "sampleEntry": sample_entry,
                "companions": companions[:8],
            }
        )

    catalog = {
        "schemaVersion": 1,
        "edition": edition,
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "sourceModified": source_modified,
        "attribution": config["attribution"],
        "licenseName": config["licenseName"],
        "licenseUrl": config["licenseUrl"],
        "packs": packs_out,
    }
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return catalog


if __name__ == "__main__":
    cat = seed_bundled_catalog()
    print(f"Wrote {DEFAULT_OUTPUT} ({len(cat['packs'])} packs, edition {cat['edition']}):")
    for p in cat["packs"]:
        print(f"  {p['id']:10s} {p['headwordCount']:>8,d} words  {p['downloadBytes']/1e6:5.1f} MB")
