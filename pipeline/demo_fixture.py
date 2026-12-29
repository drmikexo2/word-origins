"""Build a realistic multi-pack local demo catalog (for fast local Mac app & integration testing)."""

from __future__ import annotations

import argparse
import gzip
import json
from pathlib import Path
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from pipeline.catalog_publish import publish_catalog  # noqa: E402
from pipeline.catalog_stage import stage_catalog  # noqa: E402
from pipeline.pack_build import build_pack  # noqa: E402

DEMO_RECORDS = [
    # English (+ Middle English, Old English)
    dict(
        word="limit", lang="English", lang_code="en", pos="noun",
        etymology_text="From Middle English limit, from Old French limit, from oblique stem of Latin līmes, līmit- (“a cross-path or balk between fields, hence a boundary, border, limit”). Displaced native Old English ġemǣre.",
        etymology_links=[
            ["limit", "limit#Middle_English"], ["limit", "limit#Old_French"],
            ["līmes", "limes#Latin"], ["ġemǣre", "gemære#Old_English"],
        ],
        senses=[dict(glosses=["A restriction; a bound beyond which one may not go."])],
    ),
    dict(
        word="limit", lang="Middle English", lang_code="enm", pos="noun",
        etymology_text="Borrowed from Old French limit, from Latin līmes.",
        etymology_links=[["limit", "limit#Old_French"], ["līmes", "limes#Latin"]],
        senses=[dict(glosses=["boundary, limit"])],
    ),
    dict(
        word="gemære", lang="Old English", lang_code="ang", pos="noun",
        etymology_text="From Proto-Germanic *gamairiją, from Proto-Indo-European *moyros.",
        etymology_links=[["*gamairiją", "Reconstruction:Proto-Germanic/gamairiją"]],
        senses=[dict(glosses=["boundary, border, limit"])],
    ),
    dict(
        word="etymology", lang="English", lang_code="en", pos="noun",
        etymology_text="From Middle English ethimologie, from Old French ethimologie, from Latin etymologia, from Ancient Greek ἐτυμολογία (“study of the true sense of a word”), from ἔτυμος (“true”) + λόγος (“word, account”).",
        etymology_links=[
            ["etymologia", "etymologia#Latin"],
            ["ἐτυμολογία", "ἐτυμολογία#Ancient_Greek"],
            ["λόγος", "λόγος#Ancient_Greek"],
        ],
        senses=[dict(glosses=["The study of the historical development of languages and words."])],
    ),
    dict(
        word="serendipity", lang="English", lang_code="en", pos="noun",
        etymology_text="Coined by Horace Walpole in 1754 from the Persian fairy tale The Three Princes of Serendip, from Arabic سرنديب, ultimately from Sanskrit सिंहलद्वीप (“Sri Lanka”).",
        etymology_links=[["सरنديب", "سرنديب#Arabic"]],
        senses=[dict(glosses=["An unsought, unintended, or unexpected fortunate discovery."])],
    ),
    dict(
        word="tempura", lang="English", lang_code="en", pos="noun",
        etymology_text="Borrowed from Japanese 天ぷら, ultimately from Portuguese têmpora (“Ember days”), from Latin tempora (“times”).",
        etymology_links=[
            ["天ぷら", "天ぷら#Japanese"],
            ["têmpora", "têmpora#Portuguese"],
            ["tempora", "tempus#Latin"],
        ],
        senses=[dict(glosses=["A Japanese dish of seafood or vegetables dipped in batter and deep-fried."])],
    ),
    dict(
        word="chocolate", lang="English", lang_code="en", pos="noun",
        etymology_text="Borrowed from Spanish chocolate, from Classical Nahuatl chocolatl.",
        etymology_links=[["chocolate", "chocolate#Spanish"], ["chocolatl", "chocolatl#Classical_Nahuatl"]],
        senses=[dict(glosses=["A food made from roasted and ground cacao seeds."])],
    ),
    dict(
        word="coffee", lang="English", lang_code="en", pos="noun",
        etymology_text="Borrowed from Dutch koffie, from Ottoman Turkish, from Arabic قهوة (“coffee”).",
        etymology_links=[["koffie", "koffie#Dutch"], ["قهوة", "قهوة#Arabic"]],
        senses=[dict(glosses=["A beverage brewed from roasted coffee beans."])],
    ),
    # Spanish (+ Old Spanish)
    dict(
        word="chocolate", lang="Spanish", lang_code="es", pos="noun",
        etymology_text="Borrowed from Classical Nahuatl chocolatl.",
        etymology_links=[["chocolatl", "chocolatl#Classical_Nahuatl"]],
        senses=[dict(glosses=["chocolate"])],
    ),
    dict(
        word="interceder", lang="Spanish", lang_code="es", pos="verb",
        etymology_text="Borrowed from Latin intercēdere, present active infinitive of intercēdō.",
        etymology_links=[["intercēdere", "intercedo#Latin"], ["intercēdō", "intercedo#Latin"]],
        senses=[dict(glosses=["to intercede, mediate"])],
    ),
    dict(
        word="ojalá", lang="Spanish", lang_code="es", pos="interjection",
        etymology_text="From Andalusian Arabic لوشاء الله, from Arabic إن شاء الله (“if God wills it”).",
        etymology_links=[["إن شاء الله", "قهوة#Arabic"]],
        senses=[dict(glosses=["hopefully, God willing"])],
    ),
    # Japanese (+ Old Japanese)
    dict(
        word="天ぷら", lang="Japanese", lang_code="ja", pos="noun",
        etymology_text="Borrowed in the 16th century from Portuguese têmpora (“Ember days, times of fasting when meat was avoided in favor of fish and vegetables”), from Latin tempora. Compare English tempura.",
        etymology_links=[
            ["têmpora", "têmpora#Portuguese"],
            ["tempora", "tempus#Latin"],
            ["tempura", "tempura#English"],
        ],
        senses=[dict(glosses=["tempura (deep-fried battered seafood or vegetables)"])],
    ),
    dict(
        word="電話", lang="Japanese", lang_code="ja", pos="noun",
        etymology_text="Coined in Meiji-era Japan from Sino-Japanese elements 電 (“electricity”, from Middle Chinese 電) + 話 (“speech”, from Chinese 話) to translate English telephone. Later re-borrowed into Chinese 電話 and Korean 전화.",
        etymology_links=[
            ["電", "電#Middle_Chinese"],
            ["話", "話#Chinese"],
            ["電話", "電話#Chinese"],
            ["전화", "전화#Korean"],
        ],
        senses=[dict(glosses=["telephone; phone call"])],
    ),
    dict(
        word="漢字", lang="Japanese", lang_code="ja", pos="noun",
        etymology_text="From Middle Chinese 漢字 (“Han characters”), compound of 漢 (“Han dynasty”) + 字 (“character”). Cognate with Chinese 漢字.",
        etymology_links=[["漢字", "漢字#Chinese"]],
        senses=[dict(glosses=["kanji, Chinese characters used in Japanese"])],
    ),
    dict(
        word="ビール", lang="Japanese", lang_code="ja", pos="noun",
        etymology_text="Borrowed during the Edo period via rangaku from Dutch bier (“beer”), cognate with English beer.",
        etymology_links=[["bier", "bier#Dutch"]],
        senses=[dict(glosses=["beer"])],
    ),
    dict(
        word="コーヒー", lang="Japanese", lang_code="ja", pos="noun",
        etymology_text="Borrowed during the Edo period from Dutch koffie (“coffee”), ultimately from Arabic قهوة.",
        etymology_links=[["koffie", "koffie#Dutch"], ["قهوة", "قهوة#Arabic"]],
        senses=[dict(glosses=["coffee"])],
    ),
    dict(
        word="禅", lang="Japanese", lang_code="ja", pos="noun",
        etymology_text="From Middle Chinese 禪, shortening of 禪那, transcribing Sanskrit ध्यान (“meditation, contemplation”).",
        etymology_links=[["ध्यान", "ध्यान#Sanskrit"]],
        senses=[dict(glosses=["Zen Buddhism; meditation"])],
    ),
    dict(
        word="やま", lang="Japanese", lang_code="ja", pos="noun",
        etymology_text="Inherited from Old Japanese 山 (yama), from Proto-Japonic *yama.",
        etymology_links=[
            ["山", "山#Old_Japanese"],
            ["*yama", "Reconstruction:Proto-Japonic/yama"],
        ],
        senses=[dict(glosses=["mountain"])],
    ),
    dict(
        word="山", lang="Old Japanese", lang_code="ojp", pos="noun",
        etymology_text="From Proto-Japonic *yama (“mountain”).",
        etymology_links=[["*yama", "Reconstruction:Proto-Japonic/yama"]],
        senses=[dict(glosses=["mountain"])],
    ),
    # Chinese (+ Middle Chinese)
    dict(
        word="電話", lang="Chinese", lang_code="zh", pos="noun",
        etymology_text="Orthographic borrowing from Japanese 電話 (denwa), coined from Chinese roots 電 (“lightning, electricity”) + 話 (“speech”).",
        etymology_links=[["電話", "電話#Japanese"], ["話", "話#Chinese"]],
        senses=[dict(glosses=["telephone; phone call"])],
    ),
    dict(
        word="漢字", lang="Chinese", lang_code="zh", pos="noun",
        etymology_text="From 漢 (“Han Chinese”) + 字 (“character, written symbol”). Borrowed into Japanese 漢字.",
        etymology_links=[["漢字", "漢字#Japanese"]],
        senses=[dict(glosses=["Chinese character, Hanzi"])],
    ),
    dict(
        word="話", lang="Chinese", lang_code="zh", pos="noun",
        etymology_text="From Middle Chinese 話 (“speech, words”).",
        senses=[dict(glosses=["speech, language, talk"])],
    ),
    dict(
        word="電", lang="Middle Chinese", lang_code="ltc", pos="noun",
        etymology_text="From Old Chinese, originally meaning “lightning”.",
        senses=[dict(glosses=["lightning; later electricity"])],
    ),
    # French (+ Old French)
    dict(
        word="limit", lang="Old French", lang_code="fro", pos="noun",
        etymology_text="Borrowed from Latin līmes, līmitis (“boundary, border”).",
        etymology_links=[["līmes", "limes#Latin"]],
        senses=[dict(glosses=["boundary, frontier, limit"])],
    ),
    dict(
        word="limite", lang="French", lang_code="fr", pos="noun",
        etymology_text="From Old French limit, from Latin līmes.",
        etymology_links=[["limit", "limit#Old_French"], ["līmes", "limes#Latin"]],
        senses=[dict(glosses=["limit, boundary"])],
    ),
    # Latin
    dict(
        word="limes", lang="Latin", lang_code="la", pos="noun",
        etymology_text="From Proto-Italic *leimits, from Proto-Indo-European *ley- (“to bend”) or related to līmus (“oblique”).",
        etymology_links=[["*ley-", "Reconstruction:Proto-Indo-European/ley-"]],
        senses=[dict(glosses=["cross-path, boundary, border, frontier"])],
    ),
    dict(
        word="intercedo", lang="Latin", lang_code="la", pos="verb",
        etymology_text="From inter- (“between”) + cēdō (“to go, yield”).",
        senses=[dict(glosses=["to come between, intervene, intercede"])],
    ),
    dict(
        word="intercedere", lang="Latin", lang_code="la", pos="verb",
        senses=[dict(
            form_of=[dict(word="intercēdō")],
            links=[["intercēdō", "intercedo#Latin"]],
            glosses=["present active infinitive of intercēdō"],
        )],
    ),
    dict(
        word="tempus", lang="Latin", lang_code="la", pos="noun",
        etymology_text="From Proto-Italic *tempos, from Proto-Indo-European *temp- (“to stretch”).",
        senses=[dict(glosses=["time, period, season"])],
    ),
    dict(
        word="etymologia", lang="Latin", lang_code="la", pos="noun",
        etymology_text="Borrowed from Ancient Greek ἐτυμολογία.",
        etymology_links=[["ἐτυμολογία", "ἐτυμολογία#Ancient_Greek"]],
        senses=[dict(glosses=["etymology, true meaning of a word"])],
    ),
    # Ancient Greek
    dict(
        word="ἐτυμολογία", lang="Ancient Greek", lang_code="grc", pos="noun",
        etymology_text="From ἔτυμος (“true, real”) + λόγος (“word, account, study”).",
        etymology_links=[["λόγος", "λόγος#Ancient_Greek"]],
        senses=[dict(glosses=["etymology, analysis of a word's true origin"])],
    ),
    dict(
        word="λόγος", lang="Ancient Greek", lang_code="grc", pos="noun",
        etymology_text="From Proto-Indo-European *leǵ- (“to gather, collect, speak”).",
        etymology_links=[["*leǵ-", "Reconstruction:Proto-Indo-European/leǵ-"]],
        senses=[dict(glosses=["word, speech, reason, account"])],
    ),
    # Portuguese, Dutch, Arabic, Sanskrit, Korean, Nahuatl, Proto-Languages
    dict(
        word="têmpora", lang="Portuguese", lang_code="pt", pos="noun",
        etymology_text="From Latin tempora, plural of tempus (“time, season”). Borrowed into Japanese 天ぷら.",
        etymology_links=[["tempus", "tempus#Latin"], ["天ぷら", "天ぷら#Japanese"]],
        senses=[dict(glosses=["Ember days (quarterly days of fasting)"])],
    ),
    dict(
        word="bier", lang="Dutch", lang_code="nl", pos="noun",
        etymology_text="From Middle Dutch bier, from Proto-Germanic *beuzą.",
        senses=[dict(glosses=["beer"])],
    ),
    dict(
        word="koffie", lang="Dutch", lang_code="nl", pos="noun",
        etymology_text="From Ottoman Turkish, from Arabic قهوة (“coffee”). Borrowed into Japanese コーヒー and English coffee.",
        etymology_links=[["قهوة", "قهوة#Arabic"], ["コーヒー", "コーヒー#Japanese"], ["coffee", "coffee#English"]],
        senses=[dict(glosses=["coffee"])],
    ),
    dict(
        word="قهوة", lang="Arabic", lang_code="ar", pos="noun",
        etymology_text="Originally meaning a dark beverage or wine; later applied to brewed coffee beans, spreading via Ottoman Turkish to Dutch koffie and English coffee.",
        etymology_links=[["koffie", "koffie#Dutch"], ["coffee", "coffee#English"]],
        senses=[dict(glosses=["coffee"])],
    ),
    dict(
        word="ध्यान", lang="Sanskrit", lang_code="sa", pos="noun",
        etymology_text="From Proto-Indo-European *dʰyeh₂- (“to notice, contemplate”). Source of Chinese 禪 and Japanese 禅.",
        etymology_links=[["禅", "禅#Japanese"]],
        senses=[dict(glosses=["meditation, contemplation, dhyana"])],
    ),
    dict(
        word="전화", lang="Korean", lang_code="ko", pos="noun",
        etymology_text="Sino-Korean word from 電話, borrowed via Japanese 電話.",
        etymology_links=[["電話", "電話#Japanese"], ["電話", "電話#Chinese"]],
        senses=[dict(glosses=["telephone"])],
    ),
    dict(
        word="chocolatl", lang="Classical Nahuatl", lang_code="nci", pos="noun",
        etymology_text="Compound of Nahuatl elements meaning bitter or hot cacao drink; borrowed into Spanish chocolate and English chocolate.",
        etymology_links=[["chocolate", "chocolate#Spanish"], ["chocolate", "chocolate#English"]],
        senses=[dict(glosses=["chocolate drink"])],
    ),
    dict(
        word="gamairiją", lang="Proto-Germanic", lang_code="gem-pro", pos="noun",
        etymology_text="From *ga- + *mairiją (“boundary”). Ancestor of Old English gemære.",
        etymology_links=[["gemære", "gemære#Old_English"]],
        senses=[dict(glosses=["boundary, limit"])],
    ),
    dict(
        word="yama", lang="Proto-Japonic", lang_code="jpx-pro", pos="noun",
        etymology_text="Reconstructed Proto-Japonic root for mountain; ancestor of Old Japanese 山.",
        etymology_links=[["山", "山#Old_Japanese"]],
        senses=[dict(glosses=["mountain"])],
    ),
    dict(
        word="ley-", lang="Proto-Indo-European", lang_code="ine-pro", pos="root",
        etymology_text="Reconstructed Indo-European root meaning “to bend, be flexible”.",
        senses=[dict(glosses=["to bend, be flexible"])],
    ),
    dict(
        word="leǵ-", lang="Proto-Indo-European", lang_code="ine-pro", pos="root",
        etymology_text="Reconstructed Indo-European root meaning “to collect, gather, speak”; source of Ancient Greek λόγος.",
        etymology_links=[["λόγος", "λόγος#Ancient_Greek"]],
        senses=[dict(glosses=["to gather, collect, speak"])],
    ),
]


def build_demo_catalog(output_dir: Path, kit: Path, base_url: str = "http://127.0.0.1:8765") -> dict:
    output_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="wo-demo-") as tmp:
        work = Path(tmp)
        src = work / "demo.jsonl.gz"
        with gzip.open(src, "wt", encoding="utf-8") as out:
            for row in DEMO_RECORDS:
                out.write(json.dumps(row, ensure_ascii=False) + "\n")

        staged = work / "staged-out"
        summary = stage_catalog([src], staged)
        for pid in summary["activePacks"]:
            build_pack(pid, staged, kit, output_dir, edition_id="2026-12-demo")

        return publish_catalog(
            output_dir,
            staged / "citation_graph.json",
            base_url,
            output_dir / "catalog.json",
            edition="2026-12-demo",
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--kit", type=Path, default=Path.home() / "Library/Caches/WordOrigins/kit")
    parser.add_argument("--base-url", default="http://127.0.0.1:8765")
    args = parser.parse_args()
    catalog = build_demo_catalog(args.output, args.kit, args.base_url)
    print(f"Demo catalog ready at {args.output / 'catalog.json'} ({len(catalog['packs'])} packs)")


if __name__ == "__main__":
    main()
