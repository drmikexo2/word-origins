import gzip
from io import StringIO
import json
from pathlib import Path
import tempfile
import unittest
from xml.etree import ElementTree as ET

from build import BUNDLE_ID, origin_text, write_entries
from lexicon import Targets, stage


class LinkTests(unittest.TestCase):
    def test_language_specific_references_and_forms(self):
        rows = [
            dict(word="interceder", lang="Spanish", lang_code="es", pos="verb",
                 etymology_text="Derived from Latin intercēdere.",
                 etymology_links=[["intercēdere", "intercedo#Latin"]]),
            dict(word="intercedo", lang="Latin", lang_code="la", pos="verb",
                 etymology_text="From inter- + cēdō.", senses=[dict(glosses=["to intervene"])]),
            dict(word="intercedo", lang="Spanish", lang_code="es", pos="verb",
                 etymology_text="An independent history."),
            dict(word="intercedere", lang="Latin", lang_code="la", pos="verb",
                 senses=[dict(form_of=[dict(word="intercēdō")],
                              links=[["intercēdō", "intercedo#Latin"]],
                              glosses=["present infinitive of intercēdō"])]),
            dict(word="outside", lang="Spanish", lang_code="es", pos="noun",
                 etymology_text="Borrowed from Dutch woord.", etymology_links=[["woord", "woord#Dutch"]]),
            dict(word="\u0656", lang="Arabic", lang_code="ar", pos="character",
                 senses=[dict(glosses=["subscript alef"])]),
            dict(word="xf", lang="Latin", lang_code="la", pos="noun",
                 senses=[dict(glosses=["a word with no recorded history"])]),
        ]
        with tempfile.TemporaryDirectory() as temp:
            archive = Path(temp) / "sample.gz"
            with gzip.open(archive, "wt") as out:
                for row in rows:
                    print(json.dumps(row), file=out)
            db, langs = stage(Path(temp) / "data", [(archive, {"es", "la", "ar"})], origin_text)
            targets = Targets(db, langs)
            output = StringIO()
            write_entries(output, db, langs, targets, {})
            db.close()
        root = ET.fromstring('<root xmlns:d="urn:test">' + output.getvalue() + '</root>')
        mark = next(n for n in root if n.attrib["{urn:test}title"] == "◌\u0656")
        self.assertEqual(mark.find("{urn:test}index").attrib["{urn:test}value"], "\u0656")
        entries = {node.attrib["id"]: node for node in root}
        link = next(a for a in root.iter("a") if a.text == "intercēdere")
        _, _, dest, bundle = link.attrib["href"].split(":")
        self.assertEqual(bundle, BUNDLE_ID)
        self.assertEqual(entries[dest].findtext('.//span[@class="language"]'), "Latin")
        self.assertIn("to intervene", "".join(entries[dest].itertext()))
        self.assertEqual(targets.lookup("Latin", "intercedere"), targets.lookup("Latin", "intercedo"))
        self.assertIn("a word with no recorded history", "".join(root.itertext()))
        self.assertEqual(next(a for a in root.iter("a") if a.text == "woord").get("href"),
                         "https://en.wiktionary.org/wiki/woord#Dutch")
