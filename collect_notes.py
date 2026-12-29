"""Recover etymology note boundaries from Wiktionary's source and Kaikki's text."""
import argparse
import bz2
from collections import defaultdict
from dataclasses import dataclass
import gzip
import json
from pathlib import Path
import re
from xml.sax.saxutils import unescape

import mwparserfromhell as wiki
from mwparserfromhell.nodes import Template

from build import origin_text, text_key
from lexicon import LANGUAGES, VARIETIES

LANGUAGE = re.compile(r"^==([^=\n]+)==[ \t]*$", re.M)
HEADING = re.compile(r"^={2,}([^=\n]+)={2,}[ \t]*$", re.M)
ETYM = re.compile(r"Etymology(?: (\d+))?")
COLUMN = re.compile(r"col(?:\d+|umns?)?")
NOTE = re.compile(r"\{\{\s*(?:col(?:\d+|umns?)?|(?:box|col)-top)\s*[|}]", re.I)


def sections(stream):
    # A dump escapes literal angle brackets in revision text. Split complete
    # pages before decoding, so memory use stays independent of the dump size.
    tail = b""
    for chunk in iter(lambda: stream.read(4 * 1024 * 1024), b""):
        pages = (tail + chunk).split(b"</page>")
        tail = pages.pop()
        for page in pages:
            if b"<ns>0</ns>" not in page or b"Etymology" not in page:
                continue
            if b"{{col" not in page and b"{{box" not in page:
                continue
            source = page.partition(b"<text ")[2].partition(b">")[2].partition(b"</text>")[0].decode()
            languages = list(LANGUAGE.finditer(source))
            for index, match in enumerate(languages):
                language = match[1].strip()
                if language not in LANGUAGES.values() and not VARIETIES.search(language):
                    continue
                limit = languages[index + 1].start() if index + 1 < len(languages) else len(source)
                body = source[match.end():limit]
                headings = list(HEADING.finditer(body))
                for j, heading in enumerate(headings):
                    etym = ETYM.fullmatch(heading[1].strip())
                    if not etym:
                        continue
                    end = headings[j + 1].start() if j + 1 < len(headings) else len(body)
                    content = body[heading.end():end]
                    if NOTE.search(content):
                        title = page.partition(b"<title>")[2].partition(b"</title>")[0]
                        yield unescape(title.decode()), language, int(etym[1] or 0), unescape(content)


@dataclass
class Note:
    title: str
    count: int
    list_items: bool
    terminal: bool


def template_arg(node, name, default=""):
    return str(node.get(name).value).strip() if node.has(name) else default


def note_blocks(source):
    nodes = wiki.parse(source).nodes
    opened = None
    for index, node in enumerate(nodes):
        if not isinstance(node, Template):
            continue
        name = str(node.name).strip().lower()
        if COLUMN.fullmatch(name):
            title = template_arg(node, "title")
            count = sum(1 for p in node.params if str(p.name).strip().isdigit()
                        and int(str(p.name)) > 1 and str(p.value).strip())
            is_list = True
        elif name in ("box-top", "col-top"):
            arg = "1" if name == "box-top" else "2"
            title = template_arg(node, "title", template_arg(node, arg, "More information"))
            opened = (index, title, name.replace("top", "bottom"))
            continue
        elif opened and name == opened[2]:
            start, title, _ = opened
            opened = None
            # Top-level wiki paragraphs are separated by a blank line.
            # Bullets each become one line in the Kaikki extract.
            content = "".join(map(str, nodes[start + 1:index])).strip()
            count = len([p for p in re.split(r"\n\s*\n|\n(?=\*)", content) if p.strip()])
            is_list = False
        else:
            continue
        if count and title:
            tail = "".join(map(str, nodes[index + 1:])).strip()
            yield Note(wiki.parse(title).strip_code().strip(), count, is_list, not tail)


def match_layout(notes, row, text):
    lines = [p.strip() for p in text.splitlines() if p.strip()]
    aliases = {}
    for template in row.get("etymology_templates", []):
        if template["name"] == "col-top":
            aliases[template.get("args", {}).get("2")] = template.get("expansion", "")
    matches = []
    cursor = 0
    for note in notes:
        titles = {note.title, aliases.get(note.title)}
        starts = [i for i in range(cursor, len(lines)) if lines[i] in titles]
        if len(starts) != 1:
            continue
        start = starts[0]
        end = start + 1 + note.count
        # A closing box at the end of the section gives an exact boundary.
        # Kaikki can wrap a single source paragraph into several text lines.
        if note.terminal and not note.list_items:
            end = len(lines)
        if end <= start + 1 or end > len(lines) or (note.terminal and end != len(lines)):
            continue
        matches.append((start, end - start - 1, note.list_items))
        cursor = end
    return matches


def collect(sections_iter, extracts):
    candidates = {}
    for word, language, number, source in sections_iter:
        notes = list(note_blocks(source))
        if notes:
            candidates[language, word, number] = notes
    layouts = defaultdict(lambda: defaultdict(dict))
    words = {word for _, word, _ in candidates}
    for archive in extracts:
        with gzip.open(archive, "rb") as rows:
            for line in rows:
                if b'"etymology_text"' not in line:
                    continue
                row = json.loads(line)
                word = row.get("word")
                if word not in words:
                    continue
                notes = candidates.get((row.get("lang"), word, int(row.get("etymology_number") or 0)))
                if notes:
                    text = origin_text(row)
                    match = match_layout(notes, row, text)
                    if match:
                        layouts[row["lang_code"]][word][text_key(text)] = match
    return layouts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wiki_dump", type=Path)
    parser.add_argument("archives", type=Path, nargs="+")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        import indexed_bzip2
    except ImportError:
        stream = bz2.open(args.wiki_dump)
    else:
        stream = indexed_bzip2.open(str(args.wiki_dump), parallelization=4)
    with stream:
        layouts = collect(sections(stream), args.archives)
    args.output.write_text(json.dumps(layouts, ensure_ascii=False, sort_keys=True, indent=1) + "\n")


if __name__ == "__main__":
    main()
