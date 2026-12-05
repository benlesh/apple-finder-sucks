<p align="center">
  <img src="docs/images/hero.svg" alt="Apple Finder Sucks: so I made my own that sucks a little less." width="100%">
</p>

<p align="center">
  <a href="#install"><b>Install</b></a> ·
  <a href="#features"><b>Features</b></a> ·
  <a href="#what-it-isnt"><b>What it isn't</b></a> ·
  <a href="#build-from-source"><b>Build</b></a> ·
  <a href="#how-its-built"><b>How it's built</b></a> ·
  <a href="#roadmap"><b>Roadmap</b></a>
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-000000?logo=apple&logoColor=white">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="AppKit + SwiftUI" src="https://img.shields.io/badge/AppKit%20%2B%20SwiftUI-native-0969da">
  <img alt="License: CPAL 1.0" src="https://img.shields.io/badge/license-CPAL%201.0-blue">
  <img alt="Status: early" src="https://img.shields.io/badge/status-early%20%26%20opinionated-orange">
</p>

---

**Apple Finder Sucks** is a native Mac file browser for people who spend their day in folders: developers, tinkerers, anyone who has ever typed `open .` and sighed. It has real tabs, an editable path bar, hidden files that aren't hidden, a preview panel that opens itself, search that doesn't skip your dot files, and Git built right into the window.

It's written in Swift with AppKit and SwiftUI. No Electron, no web view, no account, no telemetry.

<p align="center">
  <img src="docs/images/screenshots/01-details.png" alt="The main window in Details view: tabs in the title bar, an editable path bar, favorites in the sidebar, and the preview panel on the right" width="100%">
</p>

> [!NOTE]
> Every screenshot in this README was taken by the app itself (`--snapshots`), on its built-in sample files. Nobody's real Downloads folder was harmed.

## Why

Finder is fine until you use it all day. Then you notice that hidden files are hidden, the path is somewhere you can't type into, tabs are an afterthought, search ignores half of a code project, and there's no button to open a terminal right here.

This app is what Finder would be if it were built for the person who keeps three terminals open next to it.

## Features

### Browsing

- **Tabs by default.** They live in the title bar. Drag to reorder them, or pull one out into its own window and drop it back.
- **Four views:** Details, and Small, Medium and Large icons with thumbnails for images and movies. <kbd>⌘1</kbd>–<kbd>⌘4</kbd>.
- **A path bar you can type in.** Click it or press <kbd>⌘L</kbd>, then type or paste any path. <kbd>Tab</kbd> completes, recent folders are suggested, and pasting a file's path takes you to its folder with the file selected.
- **Dot files are visible.** `.env`, `.gitignore` and `.github` show up like everything else. <kbd>⇧⌘.</kbd> hides them if you insist.
- **Better sorting.** Several sort levels, folders first, group by kind, and each folder remembers its own order. <kbd>⌘J</kbd>.
- **Sidebar** with your favorites on top (drag folders in), then drives, thumb drives and cloud drives, with eject buttons.

<p align="center">
  <img src="docs/images/screenshots/13-large-dark.png" alt="Large icons in dark mode, with photo thumbnails and several items selected" width="49%">
  <img src="docs/images/screenshots/05-grouped.png" alt="Details view grouped by kind, with folders first" width="49%">
</p>

### Preview panel

Images, movies, audio, PDFs, documents and code, right next to the list. Choose which kinds open the panel on their own in Settings, or toggle it with <kbd>⌥⌘P</kbd>. <kbd>Space</kbd> is still Quick Look.

<p align="center">
  <img src="docs/images/screenshots/04-code.png" alt="The preview panel showing a shell script with syntax colors" width="80%">
</p>

### Search that finds your stuff

Spotlight skips dot files and most project files. (In one measured folder it found 2,653 of 216,063 `package.json` files.) This app reads the disk itself: names and contents together, dot files included, with filters as chips you can remove. Results show up right in the tab, and leaving search takes you back to the folder.

<p align="center">
  <img src="docs/images/screenshots/11-search.png" alt="Search results for 'invoice' with filter chips, showing matches in file names and inside files" width="80%">
</p>

### Git, built in

Open a folder that's in a Git repository and the window knows:

- **The branch** sits at the right end of the path bar, with a count of changed files. Click it to switch or create branches, commit, stash, pull, push and fetch.
- **Marks on files** and a Git column, only in Git folders.
- **Diff, History and Blame** in the side panel, for files and folders. Click who changed a line to jump to that commit.
- **Right-click:** Git Diff, Git Add, Commit This File, Stash This File, Add to .gitignore, Discard Changes, View on GitHub, View in Pull Request, Copy GitHub Link.
- Discarding is undoable with <kbd>⌘Z</kbd>. Push is never forced. Looking at a folder never runs that repository's hooks or programs.

<p align="center">
  <img src="docs/images/screenshots/18-git.png" alt="A Git repository: the branch control in the path bar and change marks on files" width="49%">
  <img src="docs/images/screenshots/19-diff.png" alt="The Diff side of the panel, showing a changed README" width="49%">
</p>
<p align="center">
  <img src="docs/images/screenshots/20-history.png" alt="File History in the side panel" width="49%">
  <img src="docs/images/screenshots/21-blame.png" alt="Blame in the side panel, with an author beside each line" width="49%">
</p>

### Made for the terminal crowd

- **Open Terminal Here** (<kbd>⌃⌘T</kbd>) in Terminal, iTerm, Ghostty or Warp.
- **`open ~/some/folder`** in your shell opens it here instead of Finder. The app sets this up for zsh and bash the first time it opens from Applications, and Settings can turn it off. `open -a Finder .` still gets you Finder.
- **Open Claude Here** and **Open Codex Here** start those command line tools in the current folder. Each button only appears if you have the tool installed.
- **Copy Content** in the right-click menu copies all the text in a file, `Makefile` and `.env` included.
- **Copy Path** with <kbd>⌥⌘C</kbd>.

### The rest of what you'd expect

Move to Trash with a confirmation that lists what's going (and Undo), rename with <kbd>F2</kbd>, new folder, duplicate, Get Info, multi-select with the usual modifier keys, light and dark mode that follows the system, and every control labeled for VoiceOver.

### Installing is a joke (on purpose)

There's no installer and no disk image. Open the downloaded app and it offers to install itself: drag it onto the Applications folder, or press a perfectly normal button. A familiar face in the corner has opinions about which one you pick. Either way it copies itself into Applications and throws the download away.

<p align="center">
  <img src="docs/images/screenshots/installer.png" alt="The install window: drag the app to the Applications folder, or click To Install" width="70%">
</p>

## What it isn't

Honesty up front, so nobody downloads the wrong thing:

- **It is not (yet) a system-wide Finder replacement.** macOS 26 won't let any app become the default for opening folders. Apple's call refuses it, and writing the setting by hand doesn't stick. So double-clicking a folder in another app, a Dock stack or Spotlight still opens Finder. The diagram below shows exactly which routes reach this app today. A workaround is being prototyped.
- **It doesn't touch Finder.** It isn't a plugin, a skin or a hack. Finder keeps running the desktop, the Trash and every Open and Save dialog, because macOS doesn't let anyone else do those.
- **It isn't an AI app.** There's no chat panel and no API key. The Claude and Codex buttons just start the command line tools you already have, in a terminal.
- **It isn't on the Mac App Store,** and can't be: a sandboxed app isn't allowed to do what a file manager needs to.
- **It isn't notarized yet,** so the first time you open it macOS will make you click through System Settings (see [Install](#install)).
- **It isn't finished.** See the [roadmap](#roadmap). Back up anything you'd cry about, as you should anyway.
- **It isn't made by or affiliated with Apple.** The name is a feeling, not a trademark claim.

<p align="center">
  <img src="docs/images/how-folders-open.svg" alt="How a folder reaches the app today: open in Terminal and open -a work; Show in Finder is planned; double-clicking folders elsewhere and the desktop, Trash and Open/Save dialogs still go to Finder" width="100%">
</p>

## Install

**Requirements:** macOS 15 or later. Built and tested on macOS 26 on Apple silicon. Release builds are universal, but Intel Macs and macOS 15 haven't been tested yet.

1. Download `Apple-Finder-Sucks-<version>.zip` from the [latest release](https://github.com/benlesh/apple-finder-sucks/releases/latest). Safari unzips it for you.
2. Open **Apple Finder Sucks**. Because the app isn't notarized yet, macOS will say it can't be opened. Go to **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**. You only do this once.
3. Drag the app to Applications, or click the button. It installs itself, moves the download to the Trash, and opens.

**Updates:** choose **Check for Updates…** in the app menu. It reads the releases on this repository, shows the notes, and swaps itself in place after checking the download's SHA-256 and code signature. It never checks on its own.

**Uninstall:** drag it from Applications to the Trash. If you kept `open` in Terminal switched on, also delete the one commented line it added to your `~/.zshrc` (or your bash login file).

## Build from source

You need a Mac with Xcode 16 or later (Swift 6).

```bash
git clone https://github.com/benlesh/apple-finder-sucks.git
cd apple-finder-sucks
scripts/build-app.sh --open
```

That builds `build/Apple Finder Sucks.app` and opens it. Builds in the project's own `build` folder skip the install window.

| To | Run |
|---|---|
| Run the tests | `swift test` |
| Try it on fake sample files | `swift build && .build/debug/FilesApp --sample` |
| Drive the app with made-up clicks and keys, and check accessibility | `scripts/selftest.sh` |
| Take screenshots of known states (like the ones above) | `.build/debug/FilesApp --snapshots <folder>` |
| Click through the installer without installing | `open -n "build/Apple Finder Sucks.app" --args --rehearse-install` |
| Run the real installer into a temporary folder | `scripts/test-installer.sh` |
| Redraw the state machine graphs | `scripts/graphs.sh` (needs Node) |
| Print every state change while it runs | `FILES_TRACE=1 .build/debug/FilesApp` |
| Pack a release `.zip`, or publish it with `--publish` | `scripts/release.sh` |

## Keyboard shortcuts

| | |
|---|---|
| New tab / window | <kbd>⌘T</kbd> / <kbd>⌘N</kbd> |
| Close tab / reopen closed tab | <kbd>⌘W</kbd> / <kbd>⇧⌘T</kbd> |
| Next / previous tab | <kbd>⌃Tab</kbd> / <kbd>⌃⇧Tab</kbd> |
| Edit path / Go to Folder | <kbd>⌘L</kbd> / <kbd>⇧⌘G</kbd> |
| Back / forward / enclosing folder | <kbd>⌘[</kbd> / <kbd>⌘]</kbd> / <kbd>⌘↑</kbd> |
| Open / open in new tab | <kbd>⌘↓</kbd> / <kbd>⌘Return</kbd> |
| Details / small / medium / large icons | <kbd>⌘1</kbd> – <kbd>⌘4</kbd> |
| Sort and group | <kbd>⌘J</kbd> |
| Show hidden files | <kbd>⇧⌘.</kbd> |
| Preview panel | <kbd>⌥⌘P</kbd> |
| Quick Look | <kbd>Space</kbd> or <kbd>⌘Y</kbd> |
| Find | <kbd>⌘F</kbd> |
| Open Terminal here | <kbd>⌃⌘T</kbd> |
| Add to favorites | <kbd>⌃⇧⌘T</kbd> |
| New folder / duplicate / Get Info | <kbd>⇧⌘N</kbd> / <kbd>⌘D</kbd> / <kbd>⌘I</kbd> |
| Copy path | <kbd>⌥⌘C</kbd> |
| Move to Trash / Empty Trash | <kbd>⌘⌫</kbd> / <kbd>⇧⌘⌫</kbd> |
| Home / Desktop / Documents / Downloads | <kbd>⇧⌘H</kbd> / <kbd>⇧⌘D</kbd> / <kbd>⇧⌘O</kbd> / <kbd>⌥⌘L</kbd> |

<kbd>Return</kbd> opens the selected item. If your fingers want Finder's behavior, Settings can make it rename instead.

## How it's built

<p align="center">
  <img src="docs/images/architecture.svg" alt="Module diagram: FilesApp uses InstallerKit and FilesLogic; FilesLogic uses FilesCore and StateMachine; MachineGraphs draws graphs from FilesLogic" width="100%">
</p>

- **Every non-trivial behavior is a state machine**, in the spirit of XState. Machines are plain data with a pure `next(state, context, event)`; views read state and send events. There are machines for folders, search, the path editor, Git, the commit window, dragging tabs, updates, the installer and more. See [docs/state-machines.md](docs/state-machines.md).
- **The graphs are generated from the running rules,** not drawn by hand, and `swift test` fails if a saved graph is out of date. Browse them all in [docs/machines](docs/machines/).
- **The UI was built first against a fake disk** (`SampleFileSource`), then connected to the real one (`DiskFileSource`) behind the same interface. The self-test and the screenshots always use the fake one, because the self-test moves and deletes things.
- **Git runs through `git`,** never in a way that lets a repository you're just looking at run its own programs.

<p align="center">
  <a href="docs/machines/folder.svg"><img src="docs/machines/folder.svg" alt="The generated state graph for the Folder machine" width="80%"></a>
  <br><sub>The Folder machine, as drawn by <code>scripts/graphs.sh</code></sub>
</p>

More reading:

- [docs/design-notes.md](docs/design-notes.md): status, decisions and what's next
- [docs/research.md](docs/research.md): why macOS won't hand over folders, and what other projects found
- [docs/installer.md](docs/installer.md): how the app installs itself
- [docs/updates.md](docs/updates.md): how updates and releases work

## Roadmap

**Done:** real files, tabs, four views, thumbnails, preview panel, path editing, sorting and grouping, favorites and drives, search, the Git menu, diff, history, blame, `open` from the terminal, the self-installer and updates.

**Next:**

- [ ] Catch Finder windows and reopen their folder here, so double-clicking folders anywhere lands in this app
- [ ] "Show in Finder" from other apps opens here
- [ ] A real search index, so big folders are instant
- [ ] Folder sizes
- [ ] Dropping and pasting files from other apps, and Share
- [ ] Notarized builds, so there's no Open Anyway step

## Contributing

Issues and pull requests are welcome. A few house rules from the code:

- Anything with more than an on and off goes in a state machine in `Sources/FilesLogic`, with a test. Run `scripts/graphs.sh` and include the redrawn graph.
- New controls need an accessibility label, and hover text if they're icon-only. `scripts/selftest.sh` checks.
- New source files carry the same two-line license header as the others.
- Run `swift test` before you send it.

## License

[CPAL 1.0](LICENSE) (Common Public Attribution License). It's open source: use it, change it, ship it. The one catch is attribution. If you distribute it or a modified version, it has to keep showing the attribution from Exhibit B of the license (“Created by Ben Lesh”) to the people using it, the way this app's About window does.

Created by [Ben Lesh](https://github.com/benlesh), out of frustration with Apple Finder (which sucks).
