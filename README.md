<p align="center">
  <img src="docs/images/hero.svg" alt="Apple Finder Sucks: so I made my own that sucks a little less." width="100%">
</p>

<p align="center">
  <a href="#install"><b>Install</b></a> ·
  <a href="#features"><b>Features</b></a> ·
  <a href="#what-it-isnt"><b>What it isn't</b></a> ·
  <a href="#build-from-source"><b>Build</b></a> ·
  <a href="#how-its-built"><b>How it's built</b></a> ·
  <a href="#roadmap"><b>Roadmap</b></a> ·
  <a href="#privacy-and-what-it-touches"><b>Privacy</b></a> ·
  <a href="#no-warranty"><b>No warranty</b></a>
</p>

<p align="center">
  <a href="https://github.com/benlesh/apple-finder-sucks/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/benlesh/apple-finder-sucks/actions/workflows/ci.yml/badge.svg"></a>
  <a href="https://github.com/benlesh/apple-finder-sucks/actions/workflows/codeql.yml"><img alt="CodeQL" src="https://github.com/benlesh/apple-finder-sucks/actions/workflows/codeql.yml/badge.svg"></a>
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
  <img src="docs/images/screenshots/details.png" alt="A window with tabs, a sidebar of favorites and drives, a list of files in Downloads, and a preview of the selected image" width="100%">
  <br><sub>Tabs, an editable path bar, dot files shown, and a preview panel</sub>
</p>

> [!NOTE]
> Every screenshot in this README is taken by the app's own `--snapshots` mode, which runs on a built-in set of made-up sample files. No real folders appear in them.

> [!WARNING]
> This is an early, one-person project that works on your **real files**: it moves, renames and deletes them. It comes with **no warranty of any kind**. Keep backups. See [No warranty](#no-warranty).

## Why

Finder is fine until you use it all day. Then you notice that hidden files are hidden, the path is somewhere you can't type into, tabs are an afterthought, search ignores half of a code project, and there's no button to open a terminal right here.

This app is what Finder would be if it were built for the person who keeps three terminals open next to it.

## Features

### Browsing

- **Tabs by default.** They live in the title bar. Drag to reorder them, or pull one out into its own window and drop it back.
- **Four views:** Details, and Small, Medium and Large icons with thumbnails for images and movies. <kbd>⌘1</kbd>–<kbd>⌘4</kbd>.
- **One bar for paths and searches.** Click it or press <kbd>⌘L</kbd>, then type or paste any path, or just type to search. Places you go most are suggested as you type (`dl` finds Downloads), <kbd>Tab</kbd> completes paths and search filters such as `kind:` and `modified:`, and pasting a file's path takes you to its folder with the file selected. <kbd>Return</kbd> searches this folder, <kbd>⌘Return</kbd> opens a new tab, <kbd>⌥Return</kbd> searches everywhere, and <kbd>⇧⌘Return</kbd> searches the Git repository.
- **Dot files are visible.** `.env`, `.gitignore` and `.github` show up like everything else. <kbd>⇧⌘.</kbd> hides them if you insist.
- **Better sorting.** Several sort levels, folders first, group by kind, and each folder remembers its own order. <kbd>⌘J</kbd>.
- **Sidebar** with your favorites on top (drag folders in), then drives, thumb drives and cloud drives, with eject buttons.

<p align="center">
  <img src="docs/images/screenshots/path-editing.png" alt="The path bar being edited, with recent folders suggested below it" width="49%">
  <img src="docs/images/screenshots/grouped.png" alt="Files grouped by kind: folders, images, audio, documents and code" width="49%">
  <br><sub>Typing a path with suggestions · grouping by kind</sub>
</p>

<p align="center">
  <img src="docs/images/screenshots/medium-icons.png" alt="Medium icons with picture thumbnails" width="49%">
  <img src="docs/images/screenshots/large-dark.png" alt="Large icons in dark mode with picture and movie thumbnails" width="49%">
  <br><sub>Medium icons · large icons in dark mode</sub>
</p>

### Your newest files, without waiting

**Recents**, at the top of the sidebar (<kbd>⇧⌘F</kbd>), lists the files in your home folder you changed or made last, newest first, under Today, Yesterday and so on. Switch between **Recently modified** and **Recently created**, or show only images, PDFs or any other kind. It opens at once, because the app keeps the list ready in the background, and it stays current while you look at it. `node_modules`, build caches and dot folders don't clutter it up.

The same list works in any search: `invoice sort:modified` or `sort:created kind:pdf` ([more](docs/search-queries.md#the-newest-files)).

<p align="center">
  <img src="docs/images/screenshots/recents.png" alt="Recents: the newest files in the sample home folder, grouped under Today, Yesterday and earlier" width="100%">
  <br><sub>Recents, by date modified</sub>
</p>

### Preview panel

Images, movies, audio, PDFs, documents, code and 3D models, right next to the list. Models (glTF/GLB, USDZ/USD, OBJ, STL, PLY, Collada and Alembic) get a camera you can orbit with a drag, pan with ⌥-drag or a right-drag, and zoom with scroll or pinch. Double-click to reset the view; double-click a picture to open it in its app. Models sit on a gray backdrop under softbox lighting, with their color, roughness, metal and normal maps. `.env` files, `.envrc` and shell startup files like `.zshrc` get a list of their variables: copy a value, a name or the whole `NAME=value` line in one click. Values that look like passwords or tokens stay hidden until you ask, and a stray space at the end of a value is flagged instead of silently pasted or lost. Choose which kinds open the panel on their own in Settings, or toggle it with <kbd>⌥⌘P</kbd>. <kbd>Space</kbd> is still Quick Look.

<p align="center">
  <img src="docs/images/screenshots/code-preview.png" alt="A shell script shown in the preview panel" width="49%">
  <img src="docs/images/screenshots/details-dark.png" alt="A movie preview with its dimensions, length and codec, in dark mode" width="49%">
  <br><sub>Code preview · movie preview in dark mode</sub>
</p>

### Print without opening anything

Right-click a file and choose **Print…**, press <kbd>⌘P</kbd>, or use the button under the preview. PDFs, pictures and text print from here: Markdown comes out as a formatted page, code keeps its colors, and pictures turn to fit the paper. Select several files and they go out as one job. Word documents, spreadsheets and presentations are handed to the app that opens them, because only it knows how they should look. Print shows up only when everything selected can be printed.

<p align="center">
  <img src="docs/images/screenshots/print.png" alt="A shell script in the preview panel, with Open, Share, Copy path and Print buttons under it" width="100%">
  <br><sub>The Print button under the preview</sub>
</p>

### Zip, RAR and 7-Zip, without another app

- **Extract** zip, RAR, 7z, tar (also `.tar.gz`, `.tar.bz2` and `.tar.xz`), gz, bz2, xz, cab, lha and cpio files: double-click one, press <kbd>Return</kbd>, or choose Extract in the right-click menu, also for several at once. One item comes out as itself; more than one goes in a folder named after the archive. Zip files with a password ask for it.
- **Compress** a file, a folder or any selection into a zip, or choose 7z or `.tar.gz` under Compress As. No `.DS_Store` or `__MACOSX` clutter for the people you send it to.
- Nothing shows up until it's complete, nothing is ever replaced, the status bar shows progress with a stop button, and <kbd>⌘Z</kbd> takes it back.

It uses the archive tool built into macOS, which can't open RAR and 7z files with a password, or archives split into several parts. See [docs/archives.md](docs/archives.md).

### Search that finds your stuff

Spotlight skips dot files and most project files. (In one measured folder it found 2,653 of 216,063 `package.json` files.) This app reads the disk itself: names and contents together, dot files included, with filters as chips you can remove, or typed right into the search as `kind:pdf modified:thisweek -draft` ([the query language](docs/search-queries.md)). Results show up right in the tab as a page in its history, so Back returns to the folder you searched from and Forward brings the results back.

<p align="center">
  <img src="docs/images/screenshots/search.png" alt="A search for invoice showing name matches, matches inside files with the matching line, and a PDF preview" width="100%">
  <br><sub>Name matches and matches inside files, with the line that matched</sub>
</p>

### Git, built in

Open a folder that's in a Git repository and the window knows:

- **The branch** sits at the right end of the path bar, with a count of changed files. Click it to switch or create branches, commit, stash, pull, push and fetch.
- **Marks on files** and a Git column, only in Git folders.
- **Diff, History and Blame** in the side panel, for files and folders. Click who changed a line to jump to that commit.
- **Right-click:** Git Diff, Git Add, Commit This File, Stash This File, Add to .gitignore, Discard Changes, View on GitHub, View in Pull Request, Copy GitHub Link.
- Discarding is undoable with <kbd>⌘Z</kbd>. Push is never forced. Looking at a folder never runs that repository's hooks or programs.

<p align="center">
  <img src="docs/images/screenshots/git.png" alt="A Git repository folder with a Git column showing untracked, ignored, staged and changed files, and the branch button in the path bar" width="100%">
  <br><sub>The Git column and the branch button</sub>
</p>

<p align="center">
  <img src="docs/images/screenshots/git-menu.png" alt="The branch menu with commit, stash, pull, push, fetch and switch branch" width="32%">
  <img src="docs/images/screenshots/git-commit.png" alt="The commit window with a checklist of changed files and a message box" width="58%">
  <br><sub>The branch menu · committing</sub>
</p>

<p align="center">
  <img src="docs/images/screenshots/diff.png" alt="The Diff tab showing added and removed lines of README.md" width="32%">
  <img src="docs/images/screenshots/history.png" alt="The History tab listing commits for README.md" width="32%">
  <img src="docs/images/screenshots/blame.png" alt="The Blame tab showing who last changed each line" width="32%">
  <br><sub>Diff · History · Blame</sub>
</p>

### What's taking up all the space

**File > Disk Space** (<kbd>⌥⌘I</kbd>), or right-click any folder or drive, measures everything inside it once and draws it as a map: every file and folder is a box as big as the space it takes, colored by what it is. Under the map is the same folder as a list, biggest first. Selecting in one selects in the other. Double-click a folder in either to drill in, and Back or the path at the top to come out again, without measuring again. **Largest Files** lists the 200 biggest files anywhere inside. Select what you don't need and move it to the Trash, with a confirmation that says how much it frees and <kbd>⌘Z</kbd> to put it back.

**Not sure if something is safe to delete?** If you have Claude or Codex installed, **Ask Claude…** opens it in Terminal with the question already written: what each selected item is, what made it, and whether you'd miss it. You see the question first and can edit it. The agent starts in a mode for looking and not changing, and is asked only to advise, so the Trash stays up to you. It's optional, and hidden if you have neither.

Sizes are the space files really take on the disk, so files that are only in iCloud count as nothing and a file with several hard links counts once. Apps and other packages count as one item. Other drives inside the folder, macOS's own folders and the top of your Library can't be moved to the Trash from here. Folders macOS won't let it read are counted and named instead of silently left out.

<p align="center">
  <img src="docs/images/screenshots/disk-space.png" alt="The Disk Space window for a sample drive: a map of colored boxes sized by the space they take, above a list of the folders, biggest first" width="58%">
  <img src="docs/images/screenshots/disk-space-ask.png" alt="A question about a selected file, ready to edit, with buttons to open Claude or Codex" width="40%">
  <br><sub>A map and a list of what takes the space · asking an agent before you delete</sub>
</p>

### Made for the terminal crowd

- **Open Terminal Here** (<kbd>⌃⌘T</kbd>) in Terminal, iTerm, Ghostty or Warp.
- **`open ~/some/folder`** in your shell opens it here instead of Finder, for zsh and bash. `open -a Finder .` still gets you Finder.
- **`finder-sucks`** opens the folder you're in. Give it folders or files (`finder-sucks ~/src README.md`) and it opens those, with files selected in their folder. `finder-sucks --help` says the same.
- Both are set up from **Apple Finder Sucks → Install Terminal Integration…**, which shows what's installed now, explains each change, and changes nothing until you click Apply. Untick something there to remove it. The app also asks about `open` once, the first time it opens from Applications.
- **Open Claude Here** and **Open Codex Here** start those command line tools in the current folder. Each button only appears if you have the tool installed.
- **Copy Content** in the right-click menu copies all the text in a file, `Makefile` and `.env` included.
- **Copy Path** with <kbd>⌥⌘C</kbd>. With several files selected it becomes **Copy Paths**: one line, quoted where needed, ready to paste into a terminal command.

### The rest of what you'd expect

Move to Trash with a confirmation that lists what's going (and Undo), rename with <kbd>F2</kbd> or by clicking the name of the selected file, new folder, duplicate, Get Info, multi-select with the usual modifier keys, light and dark mode that follows the system, and every control labeled for VoiceOver.

<p align="center">
  <img src="docs/images/screenshots/trash-confirm.png" alt="A confirmation asking to move 3 items to the Trash, listing them" width="49%">
  <img src="docs/images/screenshots/settings.png" alt="Settings, on the Replace Finder page" width="49%">
  <br><sub>Trash asks first and lists what's going · Settings</sub>
</p>

### Installing is a joke (on purpose)

There's no installer and no disk image. Open the downloaded app and it offers to install itself: drag it onto the Applications folder, or press a perfectly normal button. A familiar face in the corner has opinions about which one you pick. Either way it copies itself into Applications and throws the download away.

<p align="center">
  <img src="docs/images/screenshots/install-choose-dark.png" alt="The install window in dark mode: drag the app onto Applications, or press a perfectly normal button" width="70%">
  <br><sub>The install window. You can guess which option the app finds weird.</sub>
</p>

## What it isn't

Honesty up front, so nobody downloads the wrong thing:

- **It is not (yet) a system-wide Finder replacement.** macOS 26 won't let any app become the default for opening folders. Apple's call refuses it, and writing the setting by hand doesn't stick. So double-clicking a folder in another app, a Dock stack or Spotlight still opens Finder. The diagram below shows exactly which routes reach this app today. A workaround is being prototyped.
- **It doesn't patch Finder.** It isn't a plugin, a skin or a hack. Finder keeps running the desktop, the Trash and every Open and Save dialog, because macOS doesn't let anyone else do those. You can [hide Finder](#hiding-finder) with two of Finder's own settings, but its Dock icon stays.
- **It isn't an AI app.** There's no chat panel and no API key. The Claude and Codex buttons just start the command line tools you already have, in a terminal.
- **It isn't on the Mac App Store,** and can't be: a sandboxed app isn't allowed to do what a file manager needs to.
- **It isn't notarized yet,** so the first time you open it macOS will make you click through System Settings (see [Install](#install)).
- **It isn't finished.** See the [roadmap](#roadmap). Back up anything you'd cry about, as you should anyway.
- **It isn't made by, endorsed by or affiliated with Apple.** The name is a feeling, not a trademark claim. Apple, Finder and macOS are trademarks of Apple Inc.

<p align="center">
  <img src="docs/images/how-folders-open.svg" alt="How a folder reaches the app today: open in Terminal and open -a work; Show in Finder is planned; double-clicking folders elsewhere and the desktop, Trash and Open/Save dialogs still go to Finder" width="100%">
</p>

## Install

**Requirements:** macOS 15 or later. Built and tested on macOS 26 on Apple silicon. Release builds are universal, but Intel Macs and macOS 15 haven't been tested yet.

1. Download `Apple-Finder-Sucks-<version>.zip` from the [latest release](https://github.com/benlesh/apple-finder-sucks/releases/latest). Safari unzips it for you; in other browsers, double-click the .zip.
2. Open **Apple Finder Sucks**. See [Getting past Gatekeeper](#getting-past-gatekeeper) below, because macOS will refuse the first time.
3. Drag the app onto Applications, or click the button. It installs itself, moves the download to the Trash, and opens.
4. Optional: choose **Apple Finder Sucks → Install Terminal Integration…** to make `open <folder>` and the `finder-sucks` command work in Terminal. See [Terminal integration](#terminal-integration).

<p align="center">
  <img src="docs/images/screenshots/install-choose.png" alt="The install window: drag Apple Finder Sucks onto Applications, or press Click To Install" width="70%">
  <br><sub>Step 3: drag onto Applications, or click the button</sub>
</p>

<p align="center">
  <img src="docs/images/screenshots/install-progress.png" alt="The installing screen with a progress bar and a note to click Allow if the Mac asks about a folder" width="70%">
  <br><sub>While it installs: if macOS asks about a folder, click Allow</sub>
</p>

### Terminal integration

**Apple Finder Sucks → Install Terminal Integration…** sets up two things. Tick what you want and click **Apply**; untick something to remove it. Nothing changes until you click Apply, and the window shows what's installed now.

- **`open <folder>` opens here.** One comment and one line go at the end of each shell settings file you tick (`~/.zshrc`, your bash login file, `~/.bashrc`). The line loads a small script inside the app that sends folders here and everything else to the normal `open`. The rest of the file is kept byte for byte, as are its permissions and a symlinked dotfile. If you delete the app, the line does nothing. zsh and bash only.
- **The `finder-sucks` command.** A symlink at `/usr/local/bin/finder-sucks` (on every Mac's PATH) pointing to a script inside the app, so it follows the app through updates. macOS asks for your password because `/usr/local/bin` belongs to the system, unless it's already yours. It never replaces a `finder-sucks` that isn't from this app.

```bash
finder-sucks                 # the folder you're in
finder-sucks ~/src ../notes  # those folders, each in a tab
finder-sucks package.json    # its folder, with the file selected
```

Open a new terminal window afterwards. Both also have switches in **Settings** (Replace Finder, and Terminal).

<p align="center">
  <img src="docs/images/screenshots/terminal-menu.png" alt="The Terminal Integration sheet: checkboxes for ~/.zshrc, ~/.bashrc and ~/.bash_profile, and one for /usr/local/bin/finder-sucks, with Cancel and Apply" width="49%">
  <img src="docs/images/screenshots/settings-terminal.png" alt="Settings, Terminal page: which terminal app to use, and the finder-sucks command with an Install button" width="49%">
  <br><sub>Step 4: pick what to set up, then Apply · the same switches live in Settings</sub>
</p>

### Getting past Gatekeeper

Releases aren't signed with an Apple Developer ID or notarized yet, so macOS says it "can't check it for malicious software" and won't open it. That's expected, and only happens once:

1. Try to open the app, and click **Done** (or **OK**) when macOS complains.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**. You'll see *"Apple Finder Sucks" was blocked to protect your Mac*.
3. Click **Open Anyway**, confirm with your password or Touch ID, then click **Open Anyway** once more.

On macOS 15 and later, right-clicking the app and choosing Open no longer skips this; System Settings is the way.

If you'd rather use Terminal, this removes the "downloaded from the internet" mark from the app, which has the same effect. Only do this for a download you trust:

```bash
xattr -dr com.apple.quarantine "/path/to/Apple Finder Sucks.app"
```

Don't want to trust a binary from a stranger? Fair. [Build it from source](#build-from-source) instead; it's one command.

### Checking the download (optional)

Each release lists a SHA-256 digest next to the .zip. Compare it with yours:

```bash
shasum -a 256 ~/Downloads/Apple-Finder-Sucks-*.zip
```

### Updates

The app checks GitHub for a new release quietly, about once a day. The small download arrow at the end of the toolbar checks when you click it, and turns highlighted when there is a new version, staying that way until you update or skip it. Nothing is downloaded or installed until you click **Update**. You can also choose **Check for Updates…** in the app menu, and turn the automatic check off in **Settings → General**. Before swapping itself, the app checks the download's SHA-256 against GitHub's and verifies its code signature ([details](docs/updates.md)).

<p align="center">
  <img src="docs/images/screenshots/update.png" alt="The Software Update window saying version 0.2.0 is available, with release notes and Skip, Not Now and Update buttons" width="55%">
  <br><sub>What an available update looks like</sub>
</p>

### Hiding Finder

The first time the app opens from Applications, it asks whether to hide Finder. After that, **Settings → Replace Finder → Hide Finder** has the same two switches. Nothing changes unless you say so, and turning one off puts Finder's setting back exactly as it was.

- **Quit Finder** lets Finder quit (Finder's own hidden `QuitMenuItem` setting) and quits it. Finder leaves ⌘Tab and the desktop. It comes back when you click its Dock icon or the Trash, and at login, so the app quits it again each time the app opens. macOS may ask once whether the app may control Finder.
- **Hide desktop icons** (Finder's `CreateDesktop` setting) hides them even while Finder runs. Finder restarts to apply it, which closes its windows.

The Finder icon in the Dock can't be removed: that means editing the Dock inside the system volume, with System Integrity Protection, the signed system volume and FileVault turned off. The app won't ask you to do that.

### Uninstall

1. Open **Install Terminal Integration…** in the app menu, untick everything and click **Apply**. That removes the line from your `~/.zshrc`, `~/.bashrc` or bash login file, and the `finder-sucks` link. (Already deleted the app? Remove the two lines under the comment that mentions Apple Finder Sucks by hand, and run `rm /usr/local/bin/finder-sucks`, with `sudo` if it asks.)
2. Quit the app and drag it from Applications to the Trash.
3. If you turned on **Hide Finder**, turn both switches off first. (Already deleted the app? Run `defaults delete com.apple.finder QuitMenuItem; defaults delete com.apple.finder CreateDesktop; killall Finder`.)
4. Optionally, delete its settings: `defaults delete com.benlesh.apple-finder-sucks`.

## Privacy and what it touches

The app has no accounts, no analytics and no telemetry. Here is everything it does outside its own window:

| What | When | Why |
|---|---|---|
| Reads, moves, renames and trashes your files | Only when you do it | It's a file manager. Deleting goes to the Trash (and can be undone), except **Empty Trash**, which asks first |
| Asks macOS for access to Desktop, Documents, Downloads, drives and cloud folders | The first time you open one | macOS requires it. Full Disk Access is optional and only needed to list the Trash |
| Runs `git` in folders that are Git repositories | When you browse them | To show branches and changes. Looking never runs the repository's hooks or programs; Git actions that change things run only when you click them |
| Runs macOS's own `bsdtar` and `gunzip` | When you extract or compress | They do the work, on your Mac. The original files and archives stay |
| Asks `api.github.com` for the latest release of this app | About once a day, and when you choose Check for Updates | Updates. Can be turned off |
| Asks GitHub or GitLab which pull request a commit belongs to | Only when you right-click a file in a repository with a GitHub or GitLab remote | The **View in Pull Request** item. It uses your `gh` sign-in if you have one, and remembers the answer for a minute |
| Adds a comment and one line to the shell settings files you pick (`~/.zshrc`, `~/.bashrc`, your bash login file) | Only if you tick them and click Apply: when it asks, the first time it opens from Applications, or in Install Terminal Integration | So `open <folder>` in Terminal opens here. Untick it and it's removed |
| Makes the symlink `/usr/local/bin/finder-sucks`, with your password | Only if you tick it in Install Terminal Integration, or click Install in Settings | The `finder-sucks` command. Untick it and the link is removed. Nothing else in that folder is touched |
| Changes Finder's `QuitMenuItem` and `CreateDesktop` settings, quits or restarts Finder | Only if you choose it: when the app asks the first time it opens from Applications, or in Settings. Quit Finder quits it again each time the app opens | So Finder stays out of the way. Turn it off and Finder's settings are put back |
| Opens Terminal, iTerm, Ghostty, Warp, `claude` or `codex` | When you click those buttons | They run as normal programs in a terminal. The app sends nothing to them or to any AI service itself |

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
| Print | <kbd>⌘P</kbd> |
| Find | <kbd>⌘F</kbd> |
| Open Terminal here | <kbd>⌃⌘T</kbd> |
| Add to favorites | <kbd>⌃⇧⌘T</kbd> |
| New folder / duplicate / Get Info | <kbd>⇧⌘N</kbd> / <kbd>⌘D</kbd> / <kbd>⌘I</kbd> |
| Recents | <kbd>⇧⌘F</kbd> |
| Disk Space | <kbd>⌥⌘I</kbd> |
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
- [docs/search-queries.md](docs/search-queries.md): what you can type into a search
- [docs/archives.md](docs/archives.md): what can be extracted and made, and how
- [docs/installer.md](docs/installer.md): how the app installs itself
- [docs/updates.md](docs/updates.md): how updates and releases work

## Roadmap

**Done:** real files, tabs, four views, thumbnails, preview panel, path editing, sorting and grouping, favorites and drives, search, printing, the Git menu, diff, history, blame, extracting and compressing archives, `open` from the terminal, the self-installer, updates, the `finder-sucks` command, and hiding Finder.

**Next:**

- [ ] Catch Finder windows and reopen their folder here, so double-clicking folders anywhere lands in this app
- [ ] "Show in Finder" from other apps opens here
- [ ] A real search index, so big folders are instant
- [ ] Folder sizes
- [ ] Dropping and pasting files from other apps, and Share
- [ ] Notarized builds, so there's no Open Anyway step

## Contributing

**Pull requests from outside the project are not accepted,** and pull requests are turned off on this repository. This app has access to people's files, so every line of code that ships is written or reviewed by the maintainer, and the easiest way to keep it that way is to not merge code from strangers. Nothing personal.

What helps instead:

- **Bug reports and ideas** are welcome as [issues](https://github.com/benlesh/apple-finder-sucks/issues). Include your macOS version, the app version (About window), and what you did.
- **Security problems:** please don't open an issue. See [SECURITY.md](SECURITY.md) for how to report one privately.
- **Forks are fine.** The license lets you take it and make it your own, as long as you keep the attribution (below).

House rules for the code, in case you're reading it or keeping a fork:

- Anything with more than an on and off goes in a state machine in `Sources/FilesLogic`, with a test. Run `scripts/graphs.sh` and include the redrawn graph.
- New controls need an accessibility label, and hover text if they're icon-only. `scripts/selftest.sh` checks.
- New source files carry the same two-line license header as the others.
- CI builds with warnings as errors and runs `swift test` on macOS, plus CodeQL, a gitleaks secret scan and workflow linting.

## No warranty

lol. No, seriously:

**This software is provided "AS IS", without warranty of any kind,** express or implied, including that it is free of defects, fit for any particular purpose, or won't lose, move or mangle your files. You use it entirely at your own risk. In no event will the author or contributors be liable for any damages, including lost data, arising from its use. This is a summary; the binding terms are sections 7 (Disclaimer of Warranty) and 9 (Limitation of Liability) of the [LICENSE](LICENSE).

It's a file manager written by one person, in the open, for fun. Keep backups (Time Machine is free and built in).

## License

[CPAL 1.0](LICENSE) (Common Public Attribution License). It's open source: use it, change it, ship it. The one catch is attribution. If you distribute it or a modified version, it has to keep showing the attribution from Exhibit B of the license (“Created by Ben Lesh”) to the people using it, the way this app's About window does.

Created by [Ben Lesh](https://github.com/benlesh), out of frustration with Apple Finder (which sucks).
