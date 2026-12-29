import gzip
import json
from contextlib import closing
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import unittest

from build import build_staged, origin_text
from incremental import catalog
from lexicon import stage

KIT = Path.home() / "Library/Caches/WordOrigins/kit"


@unittest.skipUnless((KIT / "bin/add_body_record").is_file(), "requires Apple's Dictionary Development Kit")
class IncrementalTests(unittest.TestCase):
    def test_native_records_across_editions(self):
        def row(word, lang, text, links=()):
            return dict(word=word, lang=lang, lang_code={"Latin": "la", "Spanish": "es"}[lang],
                        pos="verb", etymology_text=text, etymology_links=links)

        def build(root, rows, previous=None):
            root.mkdir()
            archive = root / "data.gz"
            with gzip.open(archive, "wt") as stream:
                for item in rows:
                    print(json.dumps(item), file=stream)
            db, languages = stage(root / "stage", [(archive, {"es", "la"})], origin_text)
            old = catalog(previous, root) if previous else None
            bundle = root / "Word Origins.dictionary"
            build_staged(root, KIT, db, languages, bundle, old)
            native = (root / "objects/entry_body_list.txt").read_text().splitlines()
            return bundle, dict(line.split() for line in native)

        citation = row("interceder", "Spanish", "From Latin intercēdere.", [["intercēdere", "intercedo#Latin"]])
        old = row("intercedo", "Latin", "Old history.")
        steady = row("idem", "Latin", "Same history.")
        removed = row("vetus", "Latin", "Disappears.")
        added = row("ante", "Latin", "Sorted before every surviving word.")

        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            first, before = build(work / "first", [citation, old, steady, removed])
            updated = dict(old, etymology_text="New history.")
            second, after = build(work / "second", [added, citation, updated, steady], first)
            with closing(sqlite3.connect(work / "second/previous.sqlite")) as db:
                original = {word: f"e{n}" for word, n in db.execute("SELECT word,number FROM words")}
                old_digest = db.execute("SELECT digest FROM bodies WHERE id=?", (original["intercedo"],)).fetchone()[0]
            self.assertEqual(before[original["idem"]], after[original["idem"]])
            self.assertEqual(before[original["interceder"]], after[original["interceder"]])
            self.assertNotEqual(before[original["intercedo"]], after[original["intercedo"]])
            self.assertNotIn(original["vetus"], after)
            self.assertEqual(len(set(after) - set(before)), 1)

            # Read through the same catalogue again, including superseded records.
            audit = work / "audit"
            audit.mkdir()
            with closing(sqlite3.connect(catalog(second, audit))) as db:
                address, digest = db.execute("SELECT address,digest FROM bodies WHERE id=?",
                                             (original["intercedo"],)).fetchone()
                self.assertEqual(str(address), after[original["intercedo"]])
                self.assertNotEqual(digest, old_digest)

            # Exercise the native search and reference indexes in the staged edition.
            verifier = work / "verify"
            subprocess.run(["xcrun", "clang", "-fobjc-arc", "-framework", "Foundation",
                            "-framework", "CoreServices", Path(__file__).with_name("verify.m"),
                            "-o", verifier], check=True)
            subprocess.run([verifier, second], check=True)
            for word, expected in [("intercedo", "New history."), ("ante", "Sorted before"),
                                   ("idem", "Same history.")]:
                self.assertIn(expected, subprocess.check_output([verifier, second, word], text=True))
            self.assertEqual(subprocess.check_output([verifier, second, "vetus"]), b"")

            # Removing a target changes its referrer, and a new homograph
            # changes both the shared lookup and the language-specific titles.
            homograph = row("idem", "Spanish", "Another sense.")
            third, latest = build(work / "third", [added, citation, steady, homograph], second)
            self.assertNotEqual(after[original["interceder"]], latest[original["interceder"]])
            referrer = subprocess.check_output([verifier, third, "interceder"], text=True)
            self.assertIn("https://en.wiktionary.org/wiki/intercedo#Latin", referrer)
            group = subprocess.check_output([verifier, third, "idem"], text=True)
            self.assertIn("Same history.", group)
            self.assertIn("Another sense.", group)
            latin = subprocess.check_output([verifier, third, "idem (Latin)"], text=True)
            self.assertIn("Same history.", latin)
            self.assertNotIn("Another sense.", latin)
