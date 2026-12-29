import gzip
import json
from pathlib import Path
import sqlite3
import struct
import subprocess
import tempfile
import unittest
import zlib

from pipeline.catalog_publish import publish_catalog
from pipeline.catalog_stage import stable_entry_id, stage_catalog
from pipeline.demo_fixture import DEMO_RECORDS
from pipeline.pack_build import build_pack, fold_key

KIT = Path.home() / "Library/Caches/WordOrigins/kit"


class CatalogPipelineTests(unittest.TestCase):
    def test_deterministic_ids_and_folding(self):
        self.assertEqual(stable_entry_id("la", "limes"), stable_entry_id("la", "limes"))
        self.assertNotEqual(stable_entry_id("la", "limit"), stable_entry_id("en", "limit"))
        self.assertTrue(stable_entry_id("ja", "天ぷら").startswith("e"))
        self.assertEqual(fold_key("Têmpora"), "tempora")
        self.assertEqual(fold_key("ġemǣre"), "gemære")

    def test_citation_graph_recommends_japanese_companions(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            src = work / "sample.jsonl.gz"
            with gzip.open(src, "wt", encoding="utf-8") as out:
                for row in DEMO_RECORDS:
                    out.write(json.dumps(row, ensure_ascii=False) + "\n")

            staged = work / "staged"
            summary = stage_catalog([src], staged)
            self.assertIn("ja", summary["activePacks"])
            self.assertIn("zh", summary["activePacks"])

            graph = json.loads((staged / "citation_graph.json").read_text(encoding="utf-8"))
            ja_targets = {edge["packId"]: edge["linkCount"] for edge in graph["ja"]}
            # Japanese entries cite Chinese, Dutch, Portuguese, Sanskrit, Proto-Languages, Latin, English, Korean
            self.assertGreaterEqual(ja_targets["zh"], 2)
            self.assertGreaterEqual(ja_targets["nl"], 2)
            self.assertGreaterEqual(ja_targets["pt"], 1)
            self.assertGreaterEqual(ja_targets["sa"], 1)
            self.assertGreaterEqual(ja_targets["proto"], 1)

    @unittest.skipUnless((KIT / "bin/build_dict.sh").is_file(), "requires Apple's Dictionary Development Kit")
    def test_end_to_end_pack_build_search_sqlite_and_catalog(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            src = work / "sample.jsonl.gz"
            with gzip.open(src, "wt", encoding="utf-8") as out:
                for row in DEMO_RECORDS:
                    out.write(json.dumps(row, ensure_ascii=False) + "\n")

            staged = work / "staged"
            stage_catalog([src], staged, selected_pack_ids={"en", "ja", "zh", "la", "pt", "nl"})

            out_dir = work / "release"
            for pid in ("en", "ja", "zh", "la", "pt", "nl"):
                build_pack(pid, staged, KIT, out_dir, edition_id="2026-12-test", keep_bundle=True)

            # Verify search.sqlite points directly to valid compressed Body.data records
            ja_bundle = out_dir / "Word Origins — Japanese.dictionary"
            db = sqlite3.connect(ja_bundle / "Contents/Resources/search.sqlite")
            row = db.execute(
                "SELECT id, headword, body_offset, body_size FROM entries WHERE headword=?",
                ("天ぷら",),
            ).fetchone()
            self.assertIsNotNone(row)
            eid, _, offset, size = row
            raw = (ja_bundle / "Contents/Resources/Body.data").read_bytes()
            rec_size, inner, raw_len = struct.unpack_from("<III", raw, 64 + offset)
            self.assertEqual(rec_size + 4, size)
            xml_bytes = zlib.decompress(raw[64 + offset + 12 : 64 + offset + 4 + rec_size])
            self.assertEqual(len(xml_bytes), raw_len)
            xml_text = xml_bytes.decode("utf-8")
            pt_target_id = stable_entry_id("pt", "têmpora")
            self.assertIn(f"x-dictionary:r:{pt_target_id}:app.wordorigins.dict.pt", xml_text)
            db.close()

            # Verify cross-pack reference resolves in Portuguese bundle via Dictionary Services
            pt_bundle = out_dir / "Word Origins — Portuguese.dictionary"
            verifier = work / "verify_ref.m"
            verifier.write_text(r'''
#import <CoreServices/CoreServices.h>
#import <Foundation/Foundation.h>
extern DCSDictionaryRef DCSDictionaryCreate(CFURLRef);
extern CFTypeRef DCSCopyRecordForReference(DCSDictionaryRef, CFStringRef);
extern CFTypeRef DCSRecordCopyData(CFTypeRef, CFIndex);
int main(int argc, const char **argv) {
    @autoreleasepool {
        DCSDictionaryRef d = DCSDictionaryCreate((__bridge CFURLRef)[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        CFTypeRef rec = DCSCopyRecordForReference(d, (__bridge CFStringRef)@(argv[2]));
        if (!rec) return 1;
        NSString *xml = CFBridgingRelease(DCSRecordCopyData(rec, 1));
        CFRelease(rec); CFRelease(d);
        return [xml containsString:@"Ember days"] ? 0 : 2;
    }
}
''')
            subprocess.run(
                ["xcrun", "clang", "-fobjc-arc", "-framework", "Foundation", "-framework", "CoreServices",
                 str(verifier), "-o", str(work / "verify_ref")],
                check=True,
            )
            subprocess.run([str(work / "verify_ref"), str(pt_bundle), pt_target_id], check=True)

            # Verify catalog.json publishing
            catalog = publish_catalog(
                out_dir,
                staged / "citation_graph.json",
                "https://github.com/example/word-origins/releases/download/latest",
                out_dir / "catalog.json",
                edition="2026-12-test",
            )
            self.assertEqual(catalog["schemaVersion"], 1)
            ja_entry = next(p for p in catalog["packs"] if p["id"] == "ja")
            self.assertTrue(ja_entry["downloadUrl"].endswith("/word-origins-ja.aar"))
            self.assertTrue(any(c["packId"] == "zh" for c in ja_entry["companions"]))
            self.assertIsNotNone(ja_entry["sampleEntry"])


if __name__ == "__main__":
    unittest.main()
