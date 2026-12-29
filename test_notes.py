import json
from io import StringIO
from pathlib import Path
import unittest
from xml.etree import ElementTree as ET

from build import origin_text, record_history, render_history, text_key, write_language


class NoteTests(unittest.TestCase):
    def test_french_source_record(self):
        project = Path(__file__).resolve().parent
        layouts = json.loads((project / "note-layouts.json").read_text())["en"]["French"]
        histories = {}
        with (project / "examples/French.jsonl").open() as records:
            for line in records:
                row = json.loads(line)
                text = origin_text(row)
                record_history(row, text, histories, layouts)
        buf = StringIO()
        write_language(buf, "French", "en", histories)
        root = ET.fromstring('<entry xmlns:d="urn:test">' + buf.getvalue() + '</entry>')
        note = root.find('.//div[@class="note note-list"]')
        self.assertEqual(note.findtext("h3"), "cognates and miscellany")
        items = ["".join(item.itertext()) for item in note.findall(".//li")]
        self.assertEqual(items, text.splitlines()[-5:])
        self.assertIn("French vermouth", items[-1])
        self.assertEqual(root.findtext(".//div[@class='source']/a"), "Source: Wiktionary")
        self.assertEqual(len(root.findall(".//div[@class='pos']")), 1)

    def test_multiple_notes_and_text_outside(self):
        text = "Origin.\nCognates\n* A\n* B\nNotes\nA paragraph.\nOutside."
        layouts = {text_key(text): [(1, 2, False), (4, 1, False)]}
        root = ET.fromstring("<history>" + render_history(text, set(), layouts) + "</history>")
        self.assertEqual([p.text for p in root.findall("p")], ["Origin.", "Outside."])
        self.assertEqual(len(root.findall(".//li")), 2)
        self.assertEqual(root.findtext(".//div[@class='note note-prose']//p"), "A paragraph.")
        changed = render_history(text.replace("Origin.", "Edited."), set(), layouts)
        self.assertNotIn("<h3>", changed)
        self.assertIn("<li>A</li>", changed)


if __name__ == "__main__":
    unittest.main()
