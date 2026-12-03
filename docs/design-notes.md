# Design and status notes

Saved December 3, 2026. **Start here when picking the project back up.** Technical research, sources and build order are in [research.md](research.md).

## Status

- **The UI is built, on sample files only.** It never reads or changes real files. Nearly every screen in the mockups exists.
- **All non-trivial state lives in state machines**, as Ben asked. See [state-machines.md](state-machines.md) and the graphs in `docs/machines/index.html`.
- **Still unproven: opening folders from other apps in this one**, the thing that decides the project. macOS 26.6.2 refuses the normal way. See "Where we are stuck".
- Run no experiments on system settings or Finder until Ben says so. The Finder redirect prototype is proposed, not approved.
- The code is on GitHub at [benlesh/apple-finder-sucks](https://github.com/benlesh/apple-finder-sucks), on `main`. The settings backups and compiled programs are not committed; they exist only on Ben's Mac.

| Do this | With |
|---|---|
| Build and open the app | `scripts/build-app.sh --open` |
| Run the tests | `swift test` |
| Drive the app with made-up clicks and keys | `scripts/selftest.sh` |
| Take pictures of 18 known states | `.build/debug/FilesApp --snapshots <folder>` |
| Rebuild the app icon from `assets/logo.svg` (needs Google Chrome) | `scripts/icon.sh` |
| Redraw the state graphs | `scripts/graphs.sh` |
| Print every state change while it runs | `FILES_TRACE=1 .build/debug/FilesApp` |

**Not connected yet:** real files and drives, opening files, Terminal, Share, a search index, the Replace Finder settings.

**The self-test reports 15 failures.** All are clicks on headers, the path bar, sidebar rows, icons and search results, or steps that depend on them. The likely cause is that macOS ignores made-up clicks there unless the app is in front; this is not proven. Most of them have worked in the running app. One run in sixteen also failed to pull a tab out, cause unknown.

**Code:** `FilesCore` is files, sorting, search matching and the sample disk behind `FileSource`. `StateMachine` is the engine. `FilesLogic` is the machines. `FilesApp` is the windows and views.

## What Ben asked for

**Must have, or the project is for nothing:** the Mac opens folders in this app instead of Finder.

- Clean and "Apple-y", and follows the system theme
- Better sorting
- Dot files and dot folders visible
- Path shown at the top, editable, and you can paste a path to jump there
- Sidebar with favorites at the top (Downloads, Documents and so on). Add folders by dragging or by hand
- **Much better search.** Ben stressed this twice
- A button that opens a terminal in the current folder
- Tabs by default, not new windows. Tabs can be reordered or dragged out into a new window
- Details list, plus small, medium and large icons
- Preview panel that can open automatically for images, movies, PDFs, documents and audio
- Thumbnails for images and movies in icon views, maybe documents
- Everything that goes without saying: drag and drop, Delete key moves to Trash after confirming, multi-select with the standard modifier keys, and so on

Added while reviewing the mockups:

- Locations must pick up thumb drives, Google Drive and similar

Decided later:

- **Stack: Swift with AppKit + SwiftUI.** AppKit for windows, tabs, file list, icon grid, drag and drop. SwiftUI for sidebar, search filters, preview details, settings
- **UI first.** Build nearly all of the UI against a fake file source, then connect real files and search behind the same interface
- **No AI chat in the app.** Ben dropped the assistant panel on December 3, 2026. Instead, buttons open the Claude or Codex command line tool in the current folder, and each shows only if that tool is installed. They start in Terminal. On sample files they only say what they would do, because those folders don't exist
- **The name is "Apple Finder Sucks".** Ben decided this on December 3, 2026. The mockups still say [APP NAME]. The code targets keep their short `Files` names
- **Logo: Finder sucks, literally.** A glum two-tone face sucking a pacifier whose button is the spinning beach ball. Drawn for this app, not traced from Apple's icon. Edit `assets/logo.svg`, then run `scripts/icon.sh`. Ben has not approved it yet
- **License: CPAL 1.0, for Ben Lesh <ben@benlesh.com>.** Ben wants the code open source, but nobody making money from it without his name prominent in the About page. Exhibit B of `LICENSE` sets the credit; the About window (`AboutView.swift`) shows it, with the text in `AppInfo.swift`. Keep them the same. New source files need the two-line notice the others have
- **Our own solution.** Ben does not want to use ForkLift, including as a test.

## Mockups

[Finder Replacement Mockups](https://claude.ai/artifact/BYqKKftu4q1EKU6KukZWsm), private to Ben. Ben has given one piece of feedback in chat (Locations, done). Comments left on the canvas itself have not been read yet.

| # | Screen | What it proposes |
|---|---|---|
| 1 | Details view with preview | The main window, light theme |
| 2 | Large icons, dark | Thumbnails, movie lengths, multi-select |
| 3 | Small and medium icons | Both sizes on one screen for comparison |
| 4 | Editing the path | Completion with Tab, recent folders, pasting a file path selects the file |
| 5 | Pulling a tab out | Becomes its own window |
| 6 | Sorting and grouping | Several sort levels, group by kind, folders first, folder sizes, saved per folder |
| 7 | Search | Names and contents together, filters as chips, dot files included, saved searches |
| 8 | Assistant | **Dropped.** Replaced by the Claude and Codex buttons |
| 9 | Preview panel | Movie, audio, PDF and code |
| 10 | Move to Trash | Confirmation with the item list and "Don't ask again" |
| 11 | Right-click menu | Also shows dragging a folder into Favorites |
| 12 | Replace Finder | Settings screen. **Out of date:** it has a "Folders and drives" switch that does not work for folders today |

### Git controls

[Git Controls Mockups](https://claude.ai/artifact/5biZoj7HGfQkgsDgWvx3No), December 3, 2026. **Waiting for Ben's approval; nothing is built.** Ben asked for the branch control at the right end of the path bar (`master* (3)` and a chevron), Git items in the right-click menu, marks on icons, and a Git column only in Git folders.

### Choices in the mockups Ben has not confirmed

- Tabs sit in the title bar. This needs a custom tab strip; standard Mac tabs sit in their own row and already drag out
- Path bar shows breadcrumbs and turns into a text field on click or Command-L
- Toolbar order: back, forward, parent, path, search, views, sort, Terminal, Claude, Codex, preview
- Sidebar order: Favorites, Locations (with eject buttons), Saved searches, Trash
- Search opens as its own tab
- F2 renames. Return is not decided: it renames in Finder and opens in many other file managers

## Where we are stuck

Results on this Mac, in the order tried:

| Attempt | Result |
|---|---|
| Set the default with the current macOS call | Refused for folders, error -50, every time |
| Same, with the older call | Refused, error -50 |
| Same calls for drives | Works; the setting switches and switches back |
| Write the setting to the preferences file, then restart the Mac | Entry was gone after the restart, folders opened in Finder |
| Write it again in the full format, then restart only `lsd` | **Entry stayed in the file, folders still opened in Finder** |
| Redirect "Reveal in Finder" with `NSFileViewer` | Works from our own test program; not tried from other apps |

macOS 26 and later lock `public.folder` to Finder. Several other projects report the same thing; see section 1 of research.md. Apple does not document it.

### Idea in progress: catch the Finder window

A small background helper would notice a new Finder window, read its folder, close it, and open that folder in our app.

- The prototype is `spikes/finder-redirect/redirect.swift`. It ran three times and never saw the new window. **The cause is unknown**, so this neither proves nor rules out the idea.
- The calls to read Finder's window list returned without an error, and reported no windows.
- Next version: use an Accessibility observer for new windows instead of asking Finder repeatedly. Design, rules and questions to answer are in section 1 of research.md.
- If it still fails, check: whether a Finder window actually opened, and whether the script's window list skips windows it fails to read (its `try` block hides errors).
- Costs if it works: the user must let the app control Finder, a Finder window may flash, and it needs a way to open Finder on purpose.

## State of Ben's Mac

- Finder is the default for folders. Our `public.folder` entry was removed and that was checked.
- `NSFileViewer` was not set when last checked, after the final reveal test.
- One leftover: the settings file has an explicit entry making Finder the default for drives. It has the same effect as before.
- The test app `FolderProbe` was unregistered by the last undo. Rebuilding it or running the scripts registers it again.
- Up to three Finder windows named `throwaway-1` to `throwaway-3` may be open. They are safe to close.
- Settings backups: `spikes/default-folder-handler/backup/`. Do not restore one whole; other apps have changed their entries since. Use `undo.sh`, which removes only ours.

## Test programs

In `spikes/default-folder-handler/`. **The scripts marked * change system settings.**

| File | What it does |
|---|---|
| `main.swift`, `FolderProbe.app` | Stub that logs folders it receives, then passes them to Finder |
| `check.swift` | Prints which apps open folders and drives. Changes nothing |
| `reveal.swift` | Triggers a "Reveal in Finder" |
| `try-it.sh` * | Sets folders, drives and reveal, tests, restores Finder |
| `legacy-set.swift` * | The older call, folders only |
| `apply.sh` * | Writes the folder setting to the file |
| `undo.sh` * | Removes it again |
| `lsd-test.sh` * | Writes it, restarts `lsd`, tests, restores |

## Next steps

1. Get Ben's go-ahead for the Finder redirect prototype. **Not given yet.** It needs Accessibility permission. Let Ben judge the flash; that decides whether the project goes ahead.
2. Connect real files behind `FileSource`, then the search index. Opening Claude and Codex starts working with real files; connect the Terminal button the same way.
3. Read any comments on the mockups.
