# Finder replacement: research and build plan

Status, decisions and next steps are in [design-notes.md](design-notes.md).

Researched December 3, 2026 on macOS 26.6.2 with Xcode 27.2.

Each claim is marked **tested** (run on this Mac), **documented** (a source says so), or **expected** (how the API should behave, not tried yet).

## 1. Can another app open folders instead of Finder?

**Not by becoming the default folder app, on macOS 26 or later.** The route left is to redirect Finder windows, which is not proven here yet. "Reveal in Finder" and drives can be switched. Both official calls for switching folders are refused on this Mac. Writing the setting directly did not work either, even when the entry stayed in the file.

| What happens | How it is switched | Status |
|---|---|---|
| Another app or `open` opens a folder | Default app for `public.folder` | **Tested, refused.** `setDefaultApplication` and the older `LSSetDefaultRoleHandlerForContentType` both return error -50 every time, including with the macOS prompt answered. Writing the Launch Services setting directly and restarting, which is what ForkLift documents, was **inconclusive** because the entry was gone afterwards. Writing it again and restarting only `lsd` **failed**: the entry stayed, and folders still went to Finder. |
| Default app for drives | Default app for `public.volume` | **Tested:** the setting switches and switches back. Opening a drive was not tried. |
| "Reveal in Finder" in another app | Global `NSFileViewer` preference | **Tested:** the request reached our stub, not Finder, with the global setting on. |
| Desktop, Trash in the Dock, Open and Save windows | Cannot be switched | ForkLift documents the desktop and Open/Save limits. Trash is expected. |
| Dock folders, Spotlight results, apps that script Finder directly | Unknown | Not tested. One 2023 thread reports Dock "Show in Finder" failing on Catalina. |

What this means for the app:

- "Reveal" arrives as an ordinary open request with the **file's** path. The app must open the parent folder and select the file, not launch it.
- The app cannot be sandboxed. An Apple engineer says sandboxed apps cannot change default apps. That rules out the Mac App Store; it would ship as a signed, notarized download.
- macOS ignored the stub as a candidate while it lived in a temp folder. Install to `/Applications`.
- macOS asks the user to confirm default-app changes, so the app's setup screen must explain the prompt.
- Changes can fail and then work seconds later. One restore to Finder was refused, then accepted on retry. The app must check the result, not trust the call.

### Restart test, December 3: inconclusive

We wrote the `public.folder` entry the way ForkLift documents and restarted. Afterwards folders still opened in Finder, and the entry was gone from the settings file.

- The file was rewritten at 14:42:05, 50 seconds after startup. Slack, Codex, Claude and Axis had each re-registered their own link types between 14:41:46 and 14:41:58, and the rewritten file carries those changes.
- Not known: whether macOS read our entry and rejected it, or had already dropped it before the restart by saving over the file from memory.

### `lsd` test, December 3: failed

We wrote the entry in the full format macOS uses, then restarted only `lsd`, the service that owns these settings. The entry was still in the file afterwards, but macOS still named Finder as the folder app and `open ~/Downloads` never reached the stub. The entry was then removed.

The same stub can be set as the default for drives, so the block is specific to `public.folder`.

### Other projects hit the same wall

Gathered by a side session, then checked here by reading each source. None of their code was run. Apple does not document the restriction.

| Project | What it reports |
|---|---|
| [Skwir](https://github.com/skwir-org/skwir/blob/HEAD/docs/PLAN.md) | Folder default works on macOS 15.8.2. Rejected or ignored on 27.0.1 and 27.2 |
| [MacExplorer](https://github.com/binaryquest/MacExplorer/pull/16) | Works on 15.8.2. Both calls rejected on 27.2.1 |
| [Better Finder](https://github.com/p1ratedev/better-finder/pull/2) | Error -50 on macOS 26, even when setting Finder itself |
| [Folio](https://github.com/shootdaj/folio) | Error -50 measured on 26.4.1 |
| [TheExplorer](https://github.com/gego144/TheExplorer) | macOS 26 drops a handwritten folder entry at login. This likely explains why ours vanished after the restart |
| [Explorer](https://github.com/jackn11/explorer) | Disagrees: says a handwritten entry applies from the next login. No test found to support it |

Our full-format entry has not been tried across a real logout. Given the reports above, it is not worth another restart.

### Recommended route

1. **Stop trying to own `public.folder`** on macOS 26 and later. It could be offered on macOS 15.
2. **Set `NSFileViewer`** for "Show in Finder" and "Reveal in Finder". Better Finder notes that a reveal and an open look identical, so revealing a *folder* will open it instead of selecting it in its parent.
3. **Redirect the rest.** A background helper is told when Finder creates a window (an Accessibility observer), reads its folder, opens it in our app, and closes that one window. It needs two permissions: Accessibility, and Automation for Finder.

Rules for the helper:

- "Open in Finder" from our app must skip the redirect.
- Leave windows with no folder behind them alone, such as AirDrop, Recents and Network.
- Handle Finder reusing an existing window for a new folder.
- Make closing the Finder window optional.
- If the helper is off or crashes, folders simply open in Finder.

Existing examples of the idea: [BugOS](https://github.com/Haydebug/BugOS/blob/main/Sources/BugExplorer/FinderRedirect.swift) (event driven, waits 0.15 s before reading the folder), [mac-plus](https://github.com/lejunyang/mac-plus) (checks repeatedly, handles reused windows), [qspace-finder-redirector](https://github.com/Unintendedz/qspace-finder-redirector) (checks every 0.35 s, closes every Finder folder window). GitHub shows no license for BugOS or mac-plus, so **do not copy their code**. The third is MIT.

### What the prototype must answer

1. How long is the Finder window visible, and can it be hidden sooner? **Ben decides whether the flash is tolerable. That is the go or no-go.**
2. Which opens does it catch: `open`, Dock folders and stacks, Spotlight, desktop double-click, other apps?
3. Does it close only the right window when several Finder windows or tabs are open?

## 2. Stack: decided

**Ben chose this on December 3, 2026**, over SwiftUI only, Tauri and Electron.

Native Swift: AppKit for the window, tabs, file lists and drag and drop, with SwiftUI for settings and panels. Electron or Tauri would mean rebuilding native drag and drop, Quick Look, and fast lists of 100,000 rows.

## 3. How to build each feature

| Feature | Approach | Main risk |
|---|---|---|
| Details list | `NSTableView` with reusable rows | Very large folders: load names first, details after |
| Small, medium, large icons | `NSCollectionView`, three sizes | Scrolling speed depends on the thumbnail cache |
| Thumbnails | `QLThumbnailGenerator` covers images, movies, PDFs and many documents | Cancel requests for items scrolled off screen |
| Preview panel | `QLPreviewView`; AVKit for movies and audio, PDFKit for PDFs | A developer reports slow Quick Look previews on macOS 26, so load off to the side and never block selection |
| Tabs | Native window tabs already support reordering, dragging out and merging | The mockup puts tabs in the title bar, which native tabs do not do. That needs a custom tab strip and custom drag code |
| Path bar | Breadcrumbs that turn into a text field; expand `~`, accept `file://` and quoted or escaped paths | Low |
| Dot files | Read folders without the skip-hidden option; toggle with Shift-Command-Period | Low |
| Sorting | Multiple sort levels, grouping, folders first, natural numbers, saved per folder | Folder sizes need background calculation and caching |
| Sidebar favorites | Drag in, drag to reorder, plus button; stored as bookmarks so renamed folders still work | Low |
| Locations | Mounted volumes plus mount and unmount notifications cover thumb drives, external drives, disk images and network shares, with eject. Google Drive, Dropbox, OneDrive and Box normally appear in `~/Library/CloudStorage`. iCloud Drive has its own folder | No cloud drive is set up in that folder on this Mac, so this needs a test with Google Drive installed. Online-only files must not download just to show a thumbnail |
| Open Terminal here | Open the folder with the chosen app: Terminal, iTerm, Ghostty, Warp and others | Low |
| Trash | System Trash call, which returns the new location so Undo works | Network drives may have no Trash: warn that deletion is permanent |
| Copy and move | Fast clones on APFS, progress, pause, conflict choices, Undo | The highest-risk code, because bugs lose data. Needs the most tests |
| Live updates | File system events | Low |
| Theme | Follows light, dark, accent color and reduced transparency when using system colors | Low |
| Protected folders | Ask once for Full Disk Access | The user must grant it by hand |

## 4. Search

Spotlight cannot be the main engine. Measured in `~/GitHub`:

| | On disk | Spotlight finds |
|---|---|---|
| `.gitignore` files | 4,748 | 0 |
| `package.json` files | 216,063 | 2,653 |

That folder alone holds 11.1 million files. Listing them all took 25.5 seconds, and a content search for one word took 23 seconds. The index must be built once and kept current, not rebuilt per search.

Plan:

1. **Names:** our own index of every file, dot files included, kept current from file system events. Results appear as you type. Rank by match quality, recent use and location, and push `node_modules`, `.git` and caches down the list, not out of it.
2. **Contents:** Spotlight where it has coverage (PDFs, Office files), plus a ripgrep-style scan for code, text and dot folders. Results stream in.
3. **Filters:** kind, date, size, folder, tag, case, regex. Each is a removable chip.
4. **Saved searches** in the sidebar.
5. **Later:** text inside images, using Apple's on-device Vision framework.

The 0.04 second figure in the search mockup is illustrative, not a measurement.

## 5. Claude and Codex

Ben dropped the built-in assistant on December 3, 2026. The app opens the `claude` or `codex` command in the current folder instead, so it needs no API key and sends nothing itself.

- **Finding them:** apps opened from the Dock don't get a terminal's PATH, so the app also looks in the usual install folders. See `CommandLineTool.swift`.
- **Starting them:** a small `.command` file opened with Terminal. This needs no permission to control Terminal. Other terminals are not supported yet.

## 6. Features that go without saying

- **Selection:** click, Shift-click for a range, Command-click to toggle, drag a box, select all, type to jump, arrow keys. On a Mac the toggle key is Command, and Control-click opens the right-click menu.
- **Files:** copy, cut, paste, duplicate, rename, batch rename, new folder, new file, new folder from selection, compress, extract, make alias, Undo.
- **Drag and drop:** within the app and to and from others; Option copies, Command moves, folders spring open on hover.
- **Viewing:** Quick Look with Space, Get Info, permissions, tags, Open With, Share, copy path, folder sizes, free space.
- **Navigation:** back, forward, parent, recent folders, reopen closed tab, restore tabs at launch, connect to server.

Worth considering later: two panes side by side, Git status, folder comparison, duplicate finder, SFTP.

## 7. Build order

**Out of date since December 3, 2026.** Ben chose to build the UI first, on sample files, and that is done. See design-notes.md for what is next.

1. Build the Finder redirect prototype (section 1) and have Ben judge the flash. Do not start the app before that.
2. Window, sidebar, path bar, details list, dot files, sorting, Terminal button, default-app switch. This is usable daily.
3. File operations with Undo and tests; drag and drop; Trash.
4. Tabs, icon views, thumbnails, preview panel.
5. Search index, filters, contents.

## Sources

- [ForkLift manual, Default File Viewer](https://binarynights.com/manual)
- [Apple forum: permission error setting a default app](https://developer.apple.com/forums/thread/731555)
- [Dock "Show in Finder" problem, Catalina](https://talk.macpowerusers.com/t/forklift-3-default-file-viewer-with-mac-os-catalina-10-15-7/33989)
- [Path Finder: replace Finder](https://support.cocoatech.com/hc/en-us/articles/43506008623508-Make-Path-Finder-Your-Default-File-Manager-Replace-Finder) (search summary only; the page refused to load)
- [Apple forum: slow Quick Look on macOS 26](https://developer.apple.com/forums/thread/800641)
- [Apple: Quick Look UI](https://developer.apple.com/documentation/quicklookui)
- [Apple: window tab groups](https://developer.apple.com/documentation/appkit/nswindowtabgroup)
- [Spotlight and dot folders](https://discussions.apple.com/thread/2088971)
- [Finder alternatives compared, 2026](https://macos-tahoe.com/blog/best-finder-alternatives-mac-file-managers-2026/)
