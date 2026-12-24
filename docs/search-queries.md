# Search queries

A search is one line of text: words, plus `key:value` qualifiers, all of which must match, in any order. The same line is what the search field shows, what a saved search stores, and what a link carries.

```
invoice -draft "tax return" kind:pdf modified:<30d in:~/Documents
```

## Words

| Write | Finds |
| --- | --- |
| `invoice acme` | Every word in the name, or every word in the contents |
| `"tax return"` | The phrase as written |
| `-draft`, `-"old copy"` | Nothing that contains it, in the name or the contents |

## Qualifiers

Keys are case-insensitive. Values with spaces go in quotes: `in:"~/Client Work"`.

| Key | Examples | Meaning |
| --- | --- | --- |
| `in:` | `in:~/Documents`, `in:..`, `in:repo`, `in:everywhere` | Where to look. A path (relative paths start from the current folder), the nearest Git repository above the current folder, or the whole disk. Left out, it's the current folder. |
| `kind:` (`type:`) | `kind:pdf`, `kind:image`, `-kind:folder` | folder, image, movie, audio, pdf, document, spreadsheet, code, model, archive, diskimage. Several mean any of them. |
| `ext:` | `ext:swift`, `ext:tar.gz`, `-ext:md` | Names that end with it. Several mean any of them. |
| `modified:` | `today`, `yesterday`, `thisweek`, `lastweek`, `thismonth`, `thisyear` | Worked out again every time the search runs |
| | `<7d`, `>2w`, `<3m`, `<1y`, `<24h` | Newer (`<`) or older (`>`) than an age |
| | `2026-12-01`, `>=2026-12-01`, `<2026-01-01` | A day, since a day, before a day |
| | `2026-11-01..2026-11-30`, `*..2026-01-01` | A range of days, both ends included |
| `size:` | `>10MB`, `<1KB`, `1MB..1GB`, `>=4KiB` | KB, MB, GB and TB are 1000s, as in Finder. KiB, MiB, GiB and TiB are 1024s. |
| `name:` | `name:readme`, `-name:node_modules` | In the name only |
| `content:` | `content:TODO`, `-content:generated` | In the contents only |
| `hidden:` | `hidden:no` | Skip dot files and dot folders. They're included unless you say so. |
| `case:` | `case:yes` | Match upper and lower case exactly |
| `sort:` | `sort:modified`, `sort:created` | The 1,000 newest files first, by when they were changed or made. See [the newest files](#the-newest-files). |
| `regex:` | `regex:"^App.*\.swift$"` | A regular expression, matched against the name or the contents |

Inside quotes, `\"` is a quote and `\\` a backslash. Other backslashes stay as written, so regular expressions read naturally.

Dates can also be typed in everyday words in your own language, such as `modified:"last Tuesday"`. They're read with macOS's date detection and saved as one of the forms above, so a saved search means the same thing on every Mac.

An unknown key, or a value a key doesn't understand, is searched for as plain text, so `note:` or a filename with a colon still works.

## The newest files

`sort:modified` and `sort:created` list files newest first, with today's on top, instead of by how well they match. **Recents** in the sidebar is `sort:modified in:~`, and everything else works with it: `sort:created kind:pdf`, `invoice sort:modified`, `sort:modified size:>100MB in:~/Projects`.

For the home folder the answer is ready before you ask. The app reads the folder once in the background, then macOS tells it which folders change and it reads only those again. It keeps the 2,000 newest files of each kind, by either date, in `~/Library/Caches`, and catches up at the next launch on what changed while it was closed. A search that needs more than that (words inside files, or older files than it keeps) shows what it knows at once and reads the disk for the rest. Other folders and drives are always read when you ask.

These lists leave out what programs write for themselves: anything inside dot folders, `node_modules`, `bower_components`, `DerivedData` and `__pycache__`, unfinished downloads, and `.DS_Store`. In the home folder they also leave out `~/Library`, which is where iCloud Drive is kept, the Trash, and folders marked as caches with a `CACHEDIR.TAG` file. Search without `sort:`, or with `in:` that folder, to look there. Folders are only listed with `kind:folder`.

"Created" is the date the file itself carries. Files that come out of an archive or from another Mac can keep an older one.

## The canonical form

The app always writes a query the same way: words first, then `in kind ext modified size name content hidden case sort regex`, with defaults left out. `Kind:PDF invoice in:.` becomes `invoice kind:pdf`. In code that's `SearchQuery.parse(_:currentFolder:home:)` and `query.formatted(home:currentFolder:)`; a `currentFolder` of nil, for saved searches and links, always writes `in:`.
