"""Stage selected Wiktextract records on disk for a language-aware dictionary build."""

from collections import Counter, defaultdict
import gzip
import json
import re
import sqlite3
from urllib.parse import unquote

LANGUAGES = {
    "en": "English", "es": "Spanish", "la": "Latin", "grc": "Ancient Greek",
    "fr": "French", "enm": "Middle English", "osp": "Old Spanish", "de": "German",
    "ar": "Arabic", "xaa": "Andalusian Arabic", "fro": "Old French", "it": "Italian",
    "cmn": "Mandarin", "zh": "Chinese", "ja": "Japanese", "eu": "Basque",
    "ca": "Catalan", "qu": "Quechua", "nci": "Classical Nahuatl",
    "ang": "Old English", "non": "Old Norse", "tnq": "Taíno",
    "gem-pro": "Proto-Germanic", "ine-pro": "Proto-Indo-European",
}
VARIETIES = re.compile(r"\b(?:Nahuatl|Quechua)\b")
PRIMARY = {"en", "es"}


def pack(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def stage(database, sources, origin_text):
    db = sqlite3.connect(database)
    db.executescript("""
        PRAGMA journal_mode=OFF;
        PRAGMA synchronous=OFF;
        CREATE TABLE records(word TEXT, code TEXT, pos TEXT, history TEXT, links TEXT, senses TEXT);
        CREATE TABLE inflections AS SELECT * FROM records WHERE 0;
        CREATE TABLE forms(lemma TEXT, code TEXT, form TEXT);
    """)
    languages = {}
    required = set()
    for path, selected in sources:
        required.update(selected or LANGUAGES)
        with gzip.open(path, "rb") as source:
            for line in source:
                row = json.loads(line)
                code = row.get("lang_code")
                language = row.get("lang", "")
                if not code or (selected and code not in selected):
                    continue
                if code not in LANGUAGES and not VARIETIES.search(language):
                    continue
                word = row.get("word", "")
                if not word.strip():
                    continue
                languages[code] = language
                text = origin_text(row)
                senses = row.get("senses", [])
                bases = set()
                for sense in senses:
                    if not sense.get("form_of"):
                        continue
                    # The displayed lemma can carry macrons, vowel points or
                    # accent marks omitted from its actual Wiktionary page.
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
                db.executemany("INSERT INTO forms VALUES (?,?,?)", ((b, code, word) for b in bases))
                if not text and code in PRIMARY:
                    continue
                inflected = not text and bases and all(s.get("form_of") for s in senses)
                glosses = list(dict.fromkeys(g for s in senses for g in s.get("glosses", []) if g))
                if code in PRIMARY:
                    glosses = glosses[:1]
                sense_pairs = []
                if code not in PRIMARY:
                    for sense in senses:
                        if row.get("pos") == "romanization" or sense.get("alt_of") or sense.get("form_of"):
                            sense_pairs.extend(sense.get("links", ()))
                if text or glosses:
                    table = "inflections" if inflected else "records"
                    db.execute(f"INSERT INTO {table} VALUES (?,?,?,?,?,?)",
                               (word, code, row.get("pos", ""), text,
                                pack(row.get("etymology_links", [])), pack([glosses, sense_pairs])))
    missing = required - languages.keys()
    if missing:
        raise ValueError("Missing source languages: " + ", ".join(sorted(missing)))
    db.executescript("""
        CREATE INDEX by_word ON records(word, code);
        CREATE INDEX by_lemma ON forms(lemma, code);
        CREATE INDEX by_form ON forms(form, code);
        -- Standalone inflections normally index the complete base entry. Keep
        -- their sourced morphology when a base is absent or another language
        -- owns the same headword (e.g. Latin and Italian intercedere).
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
    db.commit()
    return db, languages


class Targets:
    def __init__(self, db, languages, previous=None):
        self.languages = {name: code for code, name in languages.items()}
        self.words = defaultdict(dict)
        counts = Counter()
        if previous is None:
            rows = db.execute("SELECT DISTINCT word,code,NULL FROM records ORDER BY word,code")
            next_id = 0
        else:
            # Preserve published reference IDs across insertions and deletions.
            db.execute("ATTACH DATABASE ? AS previous", (str(previous),))
            db.execute("CREATE TEMP TABLE language_names(code TEXT PRIMARY KEY, name TEXT)")
            db.executemany("INSERT INTO language_names VALUES (?,?)", languages.items())
            next_id = db.execute("SELECT coalesce(max(number), -1) + 1 FROM previous.words").fetchone()[0]
            rows = db.execute("""
                SELECT r.word, r.code, p.number FROM (SELECT DISTINCT word,code FROM records) r
                JOIN language_names l ON l.code=r.code
                LEFT JOIN previous.words p ON p.language=l.name AND p.word=r.word
                ORDER BY r.word,r.code
            """)
        for word, code, index in rows:
            if index is None:
                index = next_id
                next_id += 1
            self.words[code][word] = index
            counts[code] += 1
        for code in languages:
            if not counts[code]:
                raise ValueError(f"No usable entries for {languages[code]}")
            print(f"{languages[code]}: {counts[code]:,} headwords", flush=True)
        self.forms = defaultdict(dict)
        for lemma, code, form in db.execute("SELECT lemma, code, form FROM forms ORDER BY lemma,code"):
            target = self.words[code].get(lemma)
            if target is not None and form not in self.words[code]:
                # If several lemmas claim a form, retain the source-page link.
                earlier = self.forms[code].setdefault(form, target)
                if earlier != target:
                    self.forms[code][form] = None

    def lookup(self, language, word):
        code = self.languages.get(language)
        if not code:
            return None
        index = self.words[code].get(word)
        if index is None:
            index = self.forms[code].get(word)
        return index
