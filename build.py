"""Build a native macOS dictionary from Kaikki's English Wiktionary extracts.

Usage: python3 build.py DICTIONARY_DEVELOPMENT_KIT raw-wiktextract-data.jsonl.gz OUTPUT_DIR
The output directory and input archives are supplied by the caller.
"""

import argparse
from dataclasses import dataclass, field
from collections import defaultdict
import hashlib
import json
from io import StringIO
from pathlib import Path
from itertools import groupby
import plistlib
import re
import subprocess
import tempfile
import unicodedata
from urllib.parse import quote, unquote
from xml.sax.saxutils import escape

from incremental import catalog, kit_with_incremental_writer
from lexicon import LANGUAGES, PRIMARY, Targets, stage

TITLE = "Word Origins"
BUNDLE_ID = "local.dictionary.WordOrigins"
LICENSE = "https://creativecommons.org/licenses/by-sa/4.0/"
ILLEGAL_XML = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff\ufffe\uffff]")


def xml(value):
    return escape(ILLEGAL_XML.sub("", value), {'"': "&quot;"})


def origin_text(record):
    text = record.get("etymology_text", "").strip()
    text = text.removeprefix("See the etymology of the corresponding lemma form.").lstrip(". ")
    if text.startswith("(This etymology is missing or incomplete.") or text == "See the etymology of the corresponding lemma.":
        return ""
    # Lead with prose when Wiktextract prepends a flattened tree.
    end_of_tree = f"\n{record['lang']} {record['word']}\n"
    if text.startswith("Etymology tree\n") and end_of_tree in text:
        text = text.split(end_of_tree, 1)[1].strip() or text
    elif text.startswith("Etymology tree\n"):
        # Wiktionary may macronize or accent the displayed form differently.
        match = re.search(r"^" + re.escape(record["lang"]) + r" [^\n]+\n(?=(?:From |Borrowed |Derived |Inherited |Learned |Ultimately ))",
                          text, re.M)
        if match:
            text = text[match.end():].strip()
    return text


@dataclass
class History:
    gloss: str
    body: str
    parts: list[str] = field(default_factory=list)


PARTS = {"adj": "adjective", "adv": "adverb", "prep": "preposition", "conj": "conjunction",
         "pron": "pronoun", "det": "determiner", "intj": "interjection", "num": "numeral",
         "name": "proper noun", "proverb": "proverb", "prep_phrase": "prepositional phrase"}


def format_paragraph(text, terms):
    # Locate spans before escaping. Quoted meanings take precedence over links
    # when a word is mentioned both in the derivation and in its translation.
    spans = [(m.start(), m.end(), "meaning") for m in re.finditer("“[^”]+”", text)]
    for term in terms:
        start = text.find(term)
        while start >= 0:
            end = start + len(term)
            left_ok = start == 0 or not (term[0].isalnum() and text[start - 1].isalnum())
            right_ok = end == len(text) or not (term[-1].isalnum() and text[end].isalnum())
            if left_ok and right_ok:
                spans.append((start, end, "term"))
            start = text.find(term, end)
    # Prefer the longest term at a given position (e.g. a Latin stem pair).
    pieces = []
    cursor = 0
    for start, end, kind in sorted(spans, key=lambda item: (item[0], -item[1])):
        if start < cursor:
            continue
        pieces.append(xml(text[cursor:start]))
        value = xml(text[start:end])
        if kind == "term":
            target = terms.get(text[start:end]) if terms else None
            if target:
                pieces.append(f'<a class="term" href="{xml(target)}">{value}</a>')
            else:
                pieces.append(f'<i class="term">{value}</i>')
        else:
            pieces.append(f'<span class="meaning">{value}</span>')
        cursor = end
    pieces.append(xml(text[cursor:]))
    return "".join(pieces)


def text_key(text):
    return hashlib.sha256(text.encode()).hexdigest()


def render_lines(lines, terms, list_items=False):
    # Wiktextract retains leading asterisks for wiki bullets, but drops them
    # for items supplied as parameters of a column-list template.
    blocks = []
    for bullet, group in groupby(lines, key=lambda line: list_items or line.startswith("* ")):
        if bullet:
            items = (format_paragraph(line.removeprefix("* "), terms) for line in group)
            blocks.append("<ul>" + "".join(f"<li>{item}</li>" for item in items) + "</ul>")
        else:
            blocks.extend(f"<p>{format_paragraph(line, terms)}</p>" for line in group)
    return "\n".join(blocks)


def render_history(text, terms, layouts):
    lines = [p.strip() for p in text.splitlines() if p.strip()]
    notes = layouts.get(text_key(text), ()) if layouts else ()
    blocks = []
    cursor = 0
    for start, count, list_items in notes:
        blocks.append(render_lines(lines[cursor:start], terms))
        body = render_lines(lines[start + 1:start + 1 + count], terms, list_items)
        kind = "note-list" if "<ul>" in body else "note-prose"
        blocks.append(f'<div class="note {kind}"><h3>{xml(lines[start])}</h3>'
                      f'<div class="note-body">{body}</div></div>')
        cursor = start + count + 1
    blocks.append(render_lines(lines[cursor:], terms))
    return "\n".join(filter(None, blocks))


def wiki_url(page, section):
    return ("https://en.wiktionary.org/wiki/" + quote(page.replace(" ", "_"), safe="/:")
            + ("#" + quote(section.replace(" ", "_"), safe=":") if section else ""))


def term_links(pairs, targets):
    links = defaultdict(set)
    for label, target in pairs:
        page, _, section = target.partition("#")
        if not label or not page:
            continue
        language = unquote(section.partition(":")[0]).replace("_", " ")
        word = unquote(page).replace("_", " ")
        if page.startswith("Reconstruction:") and "/" in word:
            language, word = word.removeprefix("Reconstruction:").split("/", 1)
        elif ":" in page:
            continue
        index = targets.lookup(language, word) if targets else None
        href = (f"x-dictionary:r:e{index}:{BUNDLE_ID}" if index is not None else
                wiki_url(unquote(page), unquote(section)))
        links[label].add(href)
    # A homograph can occur in more than one language within one etymology.
    return {label: next(iter(urls)) if len(urls) == 1 else None for label, urls in links.items()}


def record_history(row, text, histories, layouts, targets=None):
    if text not in histories:
        gloss = next((g for sense in row.get("senses", []) for g in sense.get("glosses", []) if g), "")
        terms = term_links(row.get("etymology_links", ()), targets)
        histories[text] = History(gloss, render_history(text, terms, layouts))
    pos = row.get("pos", "")
    part = PARTS.get(pos, pos.replace("_", " "))
    if part and part not in histories[text].parts:
        histories[text].parts.append(part)


def write_language(output, word, code, histories, language=None, definitions=None):
    language = language or LANGUAGES[code]
    reconstructed = code.endswith("-pro")
    title = ("*" if reconstructed and not word.startswith("*") else "") + word
    output.write(f'<div class="language-entry"><div class="head"><b class="headword">{xml(title)}</b> '
                 f'<span class="language">{xml(language)}</span></div>\n')
    for text, history in histories.items():
        output.write('<div class="history">')
        label = ", ".join(history.parts)
        grouped_parts = (definitions or {}).get(text, {})
        if label and len(grouped_parts) <= 1:
            output.write(f'<div class="pos">{xml(label)}</div>\n')
        output.write(history.body + '\n')
        if grouped_parts:
            for part, glosses in grouped_parts.items():
                if len(grouped_parts) > 1:
                    output.write(f'<div class="pos">{xml(part)}</div>\n')
                for i, gloss in enumerate(glosses):
                    priority = ' d:priority="2"' if i else ''
                    output.write(f'<p{priority}>{gloss}</p>\n')
        elif len(histories) > 1 and history.gloss:
            output.write(f'<div class="sense" d:priority="2"><i>{xml(history.gloss)}</i></div>\n')
        output.write('</div>\n')
    page = f"Reconstruction:{language}/{word.lstrip('*')}" if reconstructed else word
    url = wiki_url(page, "" if reconstructed else language)
    output.write(f'<div class="source" d:priority="2"><a href="{xml(url)}">Source: Wiktionary</a></div></div>\n')


def index_title(word):
    # A leading combining mark attaches to the preceding tab in Apple's
    # index normalizer. Give the displayed title a base, keeping the raw key.
    if word and unicodedata.category(word[0]).startswith("M"):
        return "◌" + word
    return word


def write_entries(output, db, languages, targets, layouts):
    # Lowercase entries take precedence when macOS folds case in its index.
    db.create_function("capitalized", 1, lambda w: int(w != w.lower()), deterministic=True)
    db.execute("CREATE INDEX render_order ON records(capitalized(word),word)")
    records = db.execute("SELECT * FROM records ORDER BY capitalized(word),word,rowid")
    order = {c: i for i, c in enumerate(LANGUAGES)}
    for word, rows in groupby(records, key=lambda r: r[0]):
        sections = defaultdict(dict)
        definitions = defaultdict(lambda: defaultdict(lambda: defaultdict(dict)))
        for _, code, pos, history, pairs, senses in rows:
            glosses, sense_pairs = json.loads(senses)
            links = json.loads(pairs)
            row = dict(pos=pos, etymology_links=links, senses=[dict(glosses=glosses)])
            record_history(row, history, sections[code], layouts.get(code, {}).get(word), targets)
            if code not in PRIMARY:
                gloss_links = term_links(sense_pairs, targets)
                for gloss in glosses:
                    definitions[code][history][PARTS.get(pos, pos.replace("_", " "))][format_paragraph(gloss, gloss_links)] = None
        codes = sorted(sections, key=lambda c: (order.get(c, len(order)), c))
        indexes = {c: targets.words[c][word] for c in codes}
        shared = len(codes) > 1
        title = xml(index_title(word))
        entry_id = ("w" if shared else "e") + str(indexes[codes[0]])
        output.write(f'<d:entry id="{entry_id}" d:title="{title}">\n<d:index d:value="{xml(word)}" d:title="{title}"/>\n')
        forms = {f for c, f in db.execute("SELECT code,form FROM forms WHERE lemma=?", (word,)) if c in indexes}
        if any(c.endswith("-pro") for c in codes):
            forms.add("*" + word)
        lower = word.lower()
        if lower != word and forms:
            lower_forms = {f.lower() for c, f in db.execute("SELECT code,form FROM forms WHERE lemma=?", (lower,))
                           if lower in targets.words[c]}
            forms = {f for f in forms if f.lower() not in lower_forms}
        for form in sorted(forms):
            output.write(f'<d:index d:value="{xml(form)}" d:title="{title}" d:priority="2"/>\n')
        bodies = {}
        for c in codes:
            buf = StringIO()
            write_language(buf, word, c, sections[c], languages[c], definitions[c])
            bodies[c] = buf.getvalue()
            output.write(bodies[c])
        output.write('</d:entry>\n')
        if shared:
            # The ordinary lookup groups homographs. References open only the
            # requested language, even when the same spelling has many entries.
            for c in codes:
                qualified_word = f"{word} ({languages[c]})"
                qualified = xml(index_title(qualified_word))
                output.write(f'<d:entry id="e{indexes[c]}" d:title="{qualified}">\n'
                             f'<d:index d:value="{xml(qualified_word)}" d:title="{qualified}"/>\n{bodies[c]}</d:entry>\n')


def compile_bundle(kit, work, incremental=False):
    # Per-entry compression keeps large monthly builds practical under Rosetta.
    tools = kit_with_incremental_writer(kit, work) if incremental else kit.resolve() / "bin"
    command = [tools / "build_dict.sh", "-v", "10.11", "-c", "1", TITLE,
               "Source.xml", "Style.css", "Info.plist"]
    duplicates = 0
    with subprocess.Popen(command, cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, errors="replace") as compiler:
        for line in compiler.stdout:
            if "Duplicate index. Skipped [" in line:
                duplicates += 1
            else:
                print(line, end="", flush=True)
        if compiler.wait():
            raise subprocess.CalledProcessError(compiler.returncode, command)
    print(f"Compiler merged {duplicates:,} duplicate index keys.", flush=True)


def build_staged(work, kit, db, languages, bundle, previous=None):
    with (work / "Source.xml").open("w", encoding="utf-8") as output:
        output.write('<d:dictionary xmlns="http://www.w3.org/1999/xhtml" '
                     'xmlns:d="http://www.apple.com/DTDs/DictionaryService-1.0.rng">\n')
        layouts = json.loads(Path(__file__).with_name("note-layouts.json").read_text())
        targets = Targets(db, languages, previous)
        write_entries(output, db, languages, targets, layouts)
        db.close()
        del targets
        output.write("</d:dictionary>\n")
    info = dict(CFBundleIdentifier=BUNDLE_ID, CFBundleName=TITLE, CFBundleDisplayName=TITLE,
                CFBundleShortVersionString="2.0", DCSDictionaryUseSystemAppearance=True, CFBundleDevelopmentRegion="English",
                DCSDictionaryManufacturerName="Wiktionary contributors via Kaikki.org",
                DCSDictionaryCopyright=f"Adapted from English Wiktionary via Kaikki.org. CC BY-SA 4.0 · {LICENSE}",
                DCSDictionaryLanguages=[dict(DCSDictionaryIndexLanguage=code,
                                             DCSDictionaryDescriptionLanguage="en") for code in languages])
    (work / "Info.plist").write_bytes(plistlib.dumps(info))
    (work / "Style.css").write_bytes(Path(__file__).with_name("WordOrigins.css").read_bytes())
    compile_bundle(kit, work, incremental=previous is not None)
    (work / "objects" / bundle.name).rename(bundle)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--previous", type=Path, help="reuse compiled entries from this edition")
    parser.add_argument("kit", type=Path)
    parser.add_argument("inputs", nargs="+", type=Path, metavar="ARCHIVE")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if len(args.inputs) == 1:
        sources = [(args.inputs[0], None)]
    elif len(args.inputs) == 2:
        sources = list(zip(args.inputs, [{"en"}, {"es"}]))
    else:
        parser.error("Supply the full English-edition archive, or separate English and Spanish extracts")
    bundle = args.output.resolve() / f"{TITLE}.dictionary"
    if bundle.exists():
        parser.error(f"Already exists: {bundle}")
    bundle.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=bundle.parent) as tmp:
        work = Path(tmp)
        db, languages = stage(work / "entries.sqlite", sources, origin_text)
        previous = catalog(args.previous, work) if args.previous else None
        build_staged(work, args.kit, db, languages, bundle, previous)


if __name__ == "__main__":
    main()
