"""Assemble catalog.json from pack build receipts, packs.json, and citation_graph.json."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
from urllib.parse import quote

from pipeline.catalog_stage import PACKS_CONFIG, load_pack_config


def publish_catalog(
    receipts_dir: Path,
    citation_graph_path: Path,
    base_download_url: str,
    output_path: Path,
    config_path: Path = PACKS_CONFIG,
    edition: str | None = None,
) -> dict:
    config = load_pack_config(config_path)
    citation_graph = json.loads(citation_graph_path.read_text(encoding="utf-8"))

    receipts: dict[str, dict] = {}
    for receipt_file in sorted(receipts_dir.glob("*.receipt.json")):
        data = json.loads(receipt_file.read_text(encoding="utf-8"))
        receipts[data["packId"]] = data

    if not receipts:
        raise ValueError(f"No *.receipt.json files found in {receipts_dir}")

    base = base_download_url.rstrip("/")
    packs_out = []
    source_modified = None
    for p in config["packs"]:
        pid = p["id"]
        r = receipts.get(pid)
        if not r:
            continue
        source_modified = source_modified or r["sourceModified"]
        hints = p.get("companionHints", {})
        companions = []
        for edge in citation_graph.get(pid, []):
            target_id = edge["packId"]
            if target_id not in receipts:
                continue
            companions.append(
                {
                    "packId": target_id,
                    "linkCount": edge["linkCount"],
                    "reason": hints.get(target_id),
                }
            )
        # Ensure curated hints appear even if a small test fixture didn't contain every edge
        seen_targets = {c["packId"] for c in companions}
        for target_id, reason in hints.items():
            if target_id in receipts and target_id not in seen_targets:
                companions.append({"packId": target_id, "linkCount": 0, "reason": reason})

        packs_out.append(
            {
                "id": pid,
                "name": p["name"],
                "nativeName": p["nativeName"],
                "subtitle": p["subtitle"],
                "category": p["category"],
                "starterRank": p.get("starterRank", 999),
                "localePrefixes": p.get("localePrefixes", []),
                "bundleId": r["bundleId"],
                "bundleName": r["bundleName"],
                "edition": r["edition"],
                "sourceModified": r["sourceModified"],
                "headwordCount": r["headwordCount"],
                "includedLanguages": r["includedLanguages"],
                "downloadUrl": f"{base}/{quote(r['archiveName'])}",
                "archiveSha256": r["archiveSha256"],
                "downloadBytes": r["downloadBytes"],
                "installedBytes": r["installedBytes"],
                "sampleWords": p.get("sampleWords", []),
                "sampleEntry": r.get("sample"),
                "companions": companions[:8],
            }
        )

    catalog = {
        "schemaVersion": 1,
        "edition": edition or (source_modified[:10] if source_modified else datetime.now(timezone.utc).strftime("%Y-%m-%d")),
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "sourceModified": source_modified or datetime.now(timezone.utc).isoformat(),
        "attribution": config["attribution"],
        "licenseName": config["licenseName"],
        "licenseUrl": config["licenseUrl"],
        "packs": packs_out,
    }
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return catalog


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--receipts", required=True, type=Path, help="Directory containing *.receipt.json")
    parser.add_argument("--citations", required=True, type=Path, help="Path to citation_graph.json")
    parser.add_argument("--base-url", required=True, help="Base HTTPS URL where .aar archives are hosted")
    parser.add_argument("--output", required=True, type=Path, help="Path to write catalog.json")
    parser.add_argument("--config", type=Path, default=PACKS_CONFIG, help="Path to packs.json")
    parser.add_argument("--edition", help="Optional edition tag (e.g. 2026-12)")
    args = parser.parse_args()

    catalog = publish_catalog(args.receipts, args.citations, args.base_url, args.output, args.config, args.edition)
    print(f"Published catalog.json ({catalog['edition']}) with {len(catalog['packs'])} packs to {args.output}")


if __name__ == "__main__":
    main()
