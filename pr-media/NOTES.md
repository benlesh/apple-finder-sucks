# Screenshots and recordings for PRs 22–29

Everything here was captured on 2026-12-09 from the app's **sample files only** (sample home `/Users/sample`). Nothing comes from the real disk:

- The app ran with a scratch `--demo` flag that turns on the same sample mode as `--snapshots`. The demo refuses to start (exits) unless `AppState.shared.source.isSample` is true.
- Each picture is of the app's own window only (`CGWindowListCreateImage` of that one window number). There's no screen recording, no `screencapture`, no About window, no save or open panels, and nothing was copied to the clipboard.
- Settings, frecency and saved searches don't persist in sample mode, so nothing real was read or changed. Saved searches went to a temporary folder.
- Made-up extras, added only to the scratch copy of the sample data:
  - `~/Projects/api-server/.env` (fake values such as `postgres://demo:demo@localhost/app`, `sk-test-EXAMPLE` and `GREETING="hi  "`)
  - a longer `~/.zshrc` (with a fake `GITHUB_TOKEN=ghp_EXAMPLE…`)
  - `~/Projects/api-server/routes.ts`, a made-up TypeScript file
  - `~/Projects/api-server/access.log`, a generated 3.4 MB log
- The real text preview reads files from disk, so in demo runs the sample files' made-up text was written to `/tmp/afs-demo-files` and previewed from there. That folder has been deleted.

I looked at every still. For the recordings I checked contact sheets of evenly spaced frames from each one.

Layout: the stills sit at the top of each `pr-N/` folder. Each recording is a `rec-<name>/` folder of PNG frames, one every 120 ms at 1280×800, with a ready-made `rec-<name>.mp4` of the same frames next to it. `pr-N.zip` holds the whole folder.

Branch state: while I was working, PRs 22, 23, 24 and 25 were merged. PRs 26–29 were captured on their latest branch tips (26 `df8fe43`, 27 `d696d34`, 28 `f97fd6a`, 29 `c9f8d33`). PRs 22–25 were captured on the branch tips from before they merged.

## pr-22 — Open the preview when a file is selected (merged)
- 01/02: clicking an image, then `deploy.sh` (code), opens the preview by itself.
- 03: Settings › Previews with the new "Open the preview when you select a file" switch and the full kinds list.
- 04: the switch off; the kinds list greys out.
- 05: with the switch off, selecting doesn't open it, but the Preview button still does.
- Recordings: `select-opens-preview` (image, code, Markdown, PDF), `settings-switch`, `switch-off-no-preview`.

## pr-23 — .env and shell startup variables (merged; captured on main)
- 01: `.env` in the Variables view, with secrets masked.
- 02: one secret revealed with its eye.
- 03: "Show secrets" ticked.
- 04: the filter set to `LOG`. `LOG_LEVEL=debug   ` gets "Spaces after the value are left out", and `GREETING="hi  "` shows "Ends with a space".
- 05: the Text view.
- 06/07: `~/.zshrc` as variables, masked and then shown.
- Recordings: `env-variables`, `shell-startup-file`.

## pr-24 — Find in the text preview (merged)
- 01: the magnifier opens the find bar.
- 02: "session" highlighted, "1 of 22".
- 03/04: stepping next (Return) and previous (Shift-Return).
- 05/06: a contents-only search for "logout". Selecting `routes.ts` opens the preview already finding "logout", scrolled to its first match.
- Recordings: `find-in-preview`, `contents-search-jumps-to-match`.

## pr-25 — Line numbers and folding (merged)
- 01: line numbers and fold chevrons.
- 02: `findSession` folded to `{ ⋯ }`.
- 03: the doc comment folded too.
- 04: find for `x-session` opens the folded block to show the match.
- 05: line numbers in the streaming viewer for the 3.4 MB log, with "47,984 lines".
- Recordings: `fold-and-unfold`, `find-opens-folded-block`, `big-file-line-numbers`.
- **Bug seen:** in the streaming (rows) viewer the gutter is too narrow. The line numbers are drawn under the text, so from line 10 on the digits overlap the first characters of each line (see 05). The normal preview is fine.

## pr-26 — Saved searches as .afsearch files, links, export
- 01: a search page with the new Share chip.
- 02: the "Save this search" sheet.
- 03: "Acme invoices" saved and listed in the sidebar.
- 04: a made-up `Big photos.afsearch` file opened, which runs its search.
- 05: an `afs:search?q=…` link opened.
- `share-menu-output.txt`: what Copy Link, Copy as fd Command, Copy as find Command and Export Search produce for the sample search. It was written to a file instead of the clipboard.
- Recordings: `save-a-search`, `open-afsearch-file-and-link`.
- Not shown: the Share menu itself (a system menu outside the window), the export save panels (they would show real folders) and double-clicking in Finder.
- Note: the first branch tip I fetched (before `df8fe43`) didn't compile: there was an invalid escape `"\;"` in `SearchExport.swift`. The current tip builds.

## pr-27 — Searches in back/forward history
- 01: Downloads with `harbor.jpg` selected.
- 02: the search opens as a page in the same tab, not a new tab.
- 03: Back returns to Downloads with the same selection and preview.
- 04: Forward shows the results again.
- 05: "receipts" lists the exact-name folder first.
- Recordings: `search-in-back-forward-history`, `exact-name-first`.

## pr-28 — Search query language
- 01: `invoice kind:pdf in:~/Documents`, typed as one line, sets the chips (Documents, PDFs).
- 02: adding `-1038` excludes a file.
- 03: `kind:movie size:>100MB modified:<90d` sets the Movies, Over 100 MB and Last 90 days chips.
- 04: `"standup" modified:thisweek`.
- Recordings: `typing-a-query`, `dates-and-sizes`.

## pr-29 — One bar for paths and searches
- 01: focusing the bar shows frequent places (made-up visits in the sample home) and saved searches.
- 02: `dl` loosely matches Downloads.
- 03/04: `invoice kind:pdf` → Return runs the search, and the bar shows it.
- 05: date completions for `modified:y` (yesterday, thisyear, with ranges).
- 06: `kind:` completions.
- 07: the bare word `Projects` offers both "Search for" and "Go to Projects".
- Recordings: `one-bar-places-and-search`, `completions-and-go-to`.

## capture-kit/
The scratch demo mode and per-PR scripts, kept so later PRs can be captured the same way. Nothing is committed anywhere.
- `apply.sh <branch> <script>`: checks out a branch in a /tmp clone and adds `--demo`.
- `prep-env.sh`: adds the made-up sample files.
- `prep-preview.sh`: routes sample text through the real text preview.
- `run.sh <n>`: builds and runs the demo into `pr-n/`.
- `mp4.sh`: makes the videos.

To use them, clone the repo to `/tmp/afs-media` first. They expect that folder.
