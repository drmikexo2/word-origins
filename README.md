# Word Origins

An offline etymology dictionary for macOS. Explanations are in English. Click a cited term to follow its history. A local reference opens the specific language entry, including when Wiktionary displays an inflection or a spelling with diacritics. Other identifiable targets open on Wiktionary. Ordinary headword searches group shared spellings, with English and Spanish first.

The full selected lexicons supply Latin, Ancient Greek, French, Middle English, Old Spanish, German, Arabic, Andalusian Arabic, Old French, Italian, Mandarin, Chinese, Japanese, Basque, Catalan, Quechua, Classical Nahuatl, Old English, Old Norse, Taíno, Proto-Germanic and Proto-Indo-European. The builder also selects named Nahuatl and Quechua varieties from the English Wiktionary extract. Chinese covers shared character entries to which Mandarin romanizations often refer. Anglo-Norman entries are included under Old French, following [Wiktionary’s treatment](https://en.wiktionary.org/wiki/Wiktionary:About_Old_French#Anglo-Norman).

English and Spanish keep the original etymology-focused selection. For the additional languages, entries include the available English senses even when Wiktionary has no etymology. Inflection records index the lemma. Reconstructed forms can be searched with their leading asterisk.

## Use

Force-click a word, or select it and choose **Look Up** from the shortcut menu. Open **Dictionary → Settings** to change the position of **Word Origins** or disable it.

## Deploy

Every deployment finishes by refreshing the current user's macOS Look Up helpers. This includes Brave: an already-running helper can keep reading the previous dictionary even after a new bundle is installed at the same path.

For stylesheet changes, run this from any directory:

```sh
python3 ~/WordOrigins/deploy.py
```

For a new data or markup build, pass the compiled bundle:

```sh
python3 ~/WordOrigins/deploy.py --bundle "output/Word Origins.dictionary"
```

The command installs the change first, then identifies running Apple `LookupViewService` processes and the apps that own them. It waits when a lookup panel may be visible. macOS starts a fresh helper on the next lookup. The host app and its tabs stay open. A successful run reports the host and PID of each retired helper, or that there were none to refresh.

If the refresh is interrupted, rerun the same command. It checks helpers even when the installed stylesheet is already current. The refresh uses the Swift command-line tool and reads window metadata without taking screenshots or activating an app.

## Update

Run the updater at any time:

```sh
python3 ~/WordOrigins/update.py
```

The monthly LaunchAgent checks on the **first day of each month at 10 a.m. local time**. macOS coalesces calendar events missed during sleep and runs them on wake. To register or restore the job:

```sh
python3 ~/WordOrigins/update.py --schedule
launchctl print "gui/$(id -u)/local.dictionary.WordOrigins.update"
```

Updates are incremental per word. If the upstream archive and local build inputs are unchanged, the monthly check skips the build. When Kaikki publishes a new edition, the updater downloads the full compressed archive and scans it for all selected languages. All languages share one edition. [Kaikki raw English Wiktionary archive](https://kaikki.org/dictionary/rawdata.html)

The builder compares each rendered entry with its installed version, including definitions, etymologies and links. It reuses identical compiled records and appends new or changed ones to a staged copy. For example, editing the Latin entry for *intercedo* can reuse the Spanish entry for *interceder* because its link still points to the same Latin entry. An entry whose link target changes is updated too. The builder regenerates the shared search and reference indexes, so deleted entries disappear from Look Up immediately after installation. On APFS the staged copy shares unchanged body data with the installed dictionary.

Before installation, Dictionary Services follows the Spanish *interceder* link to Latin in the staged edition. Deployment then swaps the complete bundle into place and refreshes the Look Up helpers. The edition receipt records the archive SHA-256, upstream modification time, pinned compiler revision and hashes of local build inputs. Concurrent update runs are serialized. Rerunning the command retries failed work, including an interrupted helper refresh.

The cache and pinned Dictionary Development Kit live in `~/Library/Caches/WordOrigins/`. The installed edition receipt lives at `~/Library/Dictionaries/Word Origins.dictionary/Contents/Resources/edition.json`. Scheduled runs write to `~/Library/Logs/WordOrigins/update.log`. A rebuild requires Python 3.9 or newer, the macOS command-line developer tools, Rosetta on Apple silicon, and space for the source, temporary indexes, and staged bundle. Use `--force` for a clean rebuild or `--redownload` to fetch a fresh archive. The builder also rewrites the body file when obsolete records occupy more than both 128 MiB and a third of the file, or when new records could exceed the kit’s address limit.

To remove the schedule:

```sh
launchctl bootout "gui/$(id -u)/local.dictionary.WordOrigins.update"
rm ~/Library/LaunchAgents/local.dictionary.WordOrigins.update.plist
```

## Build a separate bundle

```sh
python3 ~/WordOrigins/build.py ~/Library/Caches/WordOrigins/kit \
  ~/Library/Caches/WordOrigins/source.jsonl.gz output
```

The builder refuses to overwrite an existing bundle. The original invocation with separate English and Spanish archives still builds the two-language edition. See [Apple's dictionary guide](https://developer.apple.com/library/archive/documentation/UserExperience/Conceptual/DictionaryServicesProgGuide/prepare/prepare.html) and the [pinned Dictionary Development Kit](https://github.com/SebastianSzturo/Dictionary-Development-Kit/tree/da951eef).

### Refresh Wiktionary note layouts when updating the data

Kaikki supplies the etymology text. Some Wiktionary templates keep their heading in this text but lose their list markers or box boundaries. For example, English *French* has five items under “cognates and miscellany”, while *free* has three paragraphs under “cognates, etc”. Word Origins renders source lists under a ruled heading and gives prose notes a rounded border. For typography, the reference is the first definition of *resource* in the New Oxford American Dictionary. At the default size its 14.4 CSS pixel body advances 20.16 pixels per wrapped line in both Dictionary and Look Up. Word Origins paragraphs and list items inherit the same 140% leading.

`note-layouts.json` records the positions of titled notes in the corresponding etymologies. A checksum ties each layout to the exact history text. If the text changes before the layout is refreshed, the builder keeps the new text as ordinary paragraphs and retains explicit wiki bullets.

For a new data edition, use the English Wiktionary **pages-articles.xml.bz2** dump from the snapshot used by Kaikki. This edition used the [October 1, 2026 dump](https://dumps.wikimedia.org/enwiktionary/20261001/). To refresh the source list and box annotations, regenerate the layout file and run the updater. Routine updates automatically reuse the layouts whose source text still matches. Regeneration also uses `mwparserfromhell`. Installing `indexed_bzip2` speeds up the scan.

```sh
python3 -m venv .notes-venv
.notes-venv/bin/pip install mwparserfromhell indexed_bzip2
.notes-venv/bin/python ~/WordOrigins/collect_notes.py \
  enwiktionary-YYYYMMDD-pages-articles.xml.bz2 \
  ~/Library/Caches/WordOrigins/source.jsonl.gz \
  ~/WordOrigins/note-layouts.json
```

The [raw French example](examples/French.jsonl) contains all four Kaikki records for the English headword *French*, including their shared etymology, links, templates and individual senses.

## Sources

Entry text is adapted from English Wiktionary contributors through [Kaikki.org](https://kaikki.org/dictionary/) and [Wiktextract](https://github.com/tatuylonen/wiktextract). Adapted dictionary content is licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The builder groups word histories and adds inflection indexes. The edition receipt identifies the installed source.

## Mac App & Multi-Pack Catalog

The Mac App Store application lives in `macOS/WordOriginsApp/WordOrigins.xcodeproj` (backed by the local Swift package `macOS/WordOriginsCore/`) and the monthly GitHub Actions catalog pipeline lives in `pipeline/` and `.github/workflows/publish-catalog.yml`.

### Open and run locally

```sh
open macOS/WordOriginsApp/WordOrigins.xcodeproj
```

To refresh the bundled offline catalog metadata from your installed `Word Origins.dictionary`:

```sh
python3 pipeline/seed_bundled_catalog.py
```

### Publishing real packs via GitHub Actions & App Store Connect

1. Push this repository to GitHub and run the **Publish Word Origins Catalog** workflow (`.github/workflows/publish-catalog.yml`) to compile and publish all 19 full Wiktionary `.aar` packs + `catalog.json` to GitHub Releases.
2. Point `AppState.defaultCatalogURL` in `macOS/WordOriginsApp/Sources/AppState.swift` at your repository's `releases/download/latest/catalog.json`.
3. Set your `DEVELOPMENT_TEAM` and final `PRODUCT_BUNDLE_IDENTIFIER` in `macOS/WordOriginsApp/Config.xcconfig`, then archive for App Store Connect.
