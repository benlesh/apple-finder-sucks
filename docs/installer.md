# Installing

Designed December 3, 2026. Since December 4, 2026 there is no separate installer: **the app installs itself.**

| Do this | With |
|---|---|
| Build the download, `build/Apple-Finder-Sucks-<version>.zip` | `scripts/release.sh` |
| Click through it, changing nothing | `scripts/build-app.sh`, then `open -n "build/Apple Finder Sucks.app" --args --rehearse-install` |
| Run the real thing into a temporary folder | `scripts/test-installer.sh` |
| Pictures of every screen | Start the app's program with `--install-snapshots <folder>` |

## What Ben asked for

1. Make fun of "drag it to the Applications folder", and nothing more than that. One window: "Whatever This Weird Folder Dragging Thing Is" with the app, an arrow and the folder. Then "OR". Then "Something More Normal" with a normal "Click To Install" button. Both do the same thing.
2. Set any system settings itself where it can. Where macOS will show a popup, warn first, with very simple words.
3. Leave no installer behind.

Dropped on the way, all for being too many windows or too much to read: a fake drag with a "Just kidding!" page, both ways inside the disk window, this window inside a .dmg, and a separate installer app that asked at the end whether to delete itself.

## When it happens

When the app opens, it looks at where it is. **In a folder called Applications, or inside one, it is just the app. Anywhere else it shows this window instead.** Closing the window quits, so the app can't be used from Downloads.

The project's own `build` folder doesn't count (there is a `Package.swift` next to it). Otherwise every new build would want to be installed.

## What happens

| Step | The person sees | Really happening |
|---|---|---|
| Download the .zip | The app, in Downloads | Safari unpacks it by itself. Elsewhere it takes a double-click |
| Open it | The window above, and no other | Nothing is installed yet |
| Drag or click | Steve Jobs reacts (below). Then the choice goes away, and all that is left is "Installing" and a bar | The app copies itself. The drag is drawn by us and sends the same event as the button |
| Nothing | The app opens, from Applications | The downloaded copy, and its .zip if that is still there, went to the Trash. That copy quits |

If the download can't be thrown away, it says so and has an "Open App" button.

**Jobs** leans in from the right edge, behind the folder. Ben's idea, December 4, 2026, and his meme template. The faces are cut out of it and kept in `assets/installer`.

| When | Face |
|---|---|
| The pointer is on the app | Skeptical |
| Dragging, up to 75% of the way to the folder | Pleased |
| Dragging, the last 25% | Aroused |
| Dropped in the folder | Glowing eyes, shaking faster and faster for 3 seconds. Nothing is copied until then |
| "Click To Install" | Sulky for 2 seconds, then it installs |

With Reduce Motion on, he doesn't shake or slide. Trying again after a failed install skips him.

If the app ever needs a setting that has a popup, a page about it comes between "Installing" and "It's installed".

## Decisions

- **A .zip, not a .dmg.** A .dmg always opens as a Finder window, and macOS doesn't let it start a program, so there would be two windows. A .pkg can't have its own window, and asks for a password.
- **One download for everything.** The app's own updater uses the same .zip ([updates.md](updates.md)).
- **It runs instead of the app, not on top of it.** `main.swift` picks `InstallerDelegate` or `AppDelegate`, so no files are read before it is installed.
- **No password.** It installs in `/Applications`, or in the person's own `Applications` folder if they may not write to the first.
- **The new copy is prepared and checked first, then swapped in.** A failed install leaves the old version alone. If the app is open, it is asked to quit.
- **The download mark is removed from the installed copy**, after its signature is checked. Otherwise macOS would ask a second time about what was just approved. Sparkle, the common Mac updater, does the same.
- **The download goes to the Trash without asking.** It is a move, so there is nothing left to keep. It can be undone.
- **The app asks macOS where it really is.** macOS may run a downloaded app from a hidden temporary place. If it doesn't say, the download is left where it is.
- **All flow is in one state machine**, `InstallerMachine`.

## Popups

| Popup | Warned where | Avoidable? |
|---|---|---|
| "Not Opened", then Open Anyway in System Settings | Nowhere. It comes before any window of ours, so the download page has to say it. | **Yes, by notarizing.** Needs a paid Apple Developer membership. See below |
| "Would like to access files in your Downloads folder" | One line under "Installing", only if the app is in Downloads, Desktop or Documents | No. But the app needs that folder anyway |
| "Do you want to change the default app" for drives | On its own page before it | No |

The drives page has a drawn picture of its popup, with wording from macOS 26.6.2's own files. It hasn't been compared with the real one.

## Settings

The app lists the ones it needs in its `Info.plist`, under `InstallerSettings`. The app reads its own list while installing.

| Name | Does | Popup |
|---|---|---|
| `showInFinder` | "Show in Finder" in other apps opens this app | No |
| `drives` | Opening a drive opens this app | Yes |

**The list is empty today, on purpose.** The app now opens what it is handed, but there is no switch to turn these off again. Add that before adding one to the list.

Not here: the default app for folders, because macOS 26 refuses it, and Full Disk Access, because only the app itself can tell if it has that. The installed app asks about folder access the first time it opens (below).

### Folder access

Ben, December 11, 2026: macOS's question for each protected folder (Desktop, Documents, Downloads, iCloud Drive, other drives, network volumes) should be settled at install, not the first time each folder opens. No app can grant itself access, so **the first time the installed app opens, before the other questions,** a sheet asks *Let Apple Finder Sucks open all your folders?*:

- **Open System Settings** opens Privacy & Security, Full Disk Access. The app watches for up to five minutes and comes back to the front with a note when the switch is on. One switch covers every folder and every drive connected later.
- **Ask for Each Folder** reads Desktop, Documents, Downloads and iCloud Drive (when set up) once each, so macOS asks its questions now, one after the other. Drives and network volumes are still asked about when they first open.
- **Not Now** changes nothing.

Either answer is remembered. Settings, Replace Finder, shows whether Full Disk Access is on and has both buttons. Full Disk Access is detected by opening `/Library/Application Support/com.apple.TCC/TCC.db` read-only, which only works with it and never shows a question.

The app is signed ad hoc, so macOS can tie the switch to one exact build. If a launch finds it off after it was seen on, the app asks once more, saying to turn the switch off and on again. Code: `FolderAccess.swift`.

### `open` in a terminal

Asked, not assumed (Ben, December 5, 2026; before that it was turned on for everyone). It is not part of the installing window: **the first time the installed app opens, it asks** which shell settings files to add the line to, with a checkbox for each: `.zshrc` (where `ZDOTDIR` says), the bash login file, and `.bashrc`. The login shell's main file starts ticked, and for bash also `.bashrc` if there is one. Skip changes nothing. Either answer is remembered, and after that Settings, Replace Finder, has a switch per file.

- Each file gets one comment and one line. The line says nothing when the app is deleted. The file is written whole and swapped in, keeping its permissions. Code: `TerminalOpen.swift`, `TerminalIntegration.swift`.
- fish isn't offered: `open.sh` is zsh and bash.
- Someone who deletes the line doesn't get it back.
- Only copies in `/Applications` or the person's own `Applications` do this. Builds and the installer test don't.
- fish and other shells are not supported. The switch is gray there.

### Hiding Finder

Ben, December 7, 2026: people should be asked at install. Right after the terminal question, the first time an installed copy opens, a second sheet asks **Hide Finder?** with two checkboxes: Quit Finder (ticked) and Hide desktop icons. Hide applies what is ticked; Not Now changes nothing. Either answer is remembered, and it isn't asked when either is already on. Settings, Replace Finder, has the same two switches. Code: `HideFinder.swift`; see design-notes.md.

## Signing

Without a Developer ID, every person who downloads this has to go through System Settings once. With one, that whole part disappears:

```bash
SIGN_ID="Developer ID Application: ..." NOTARY_PROFILE=name scripts/release.sh
```

`NOTARY_PROFILE` is a name saved with `xcrun notarytool store-credentials`. **This path has not been run**; the Mac it was written on has no Developer ID.

## Not tested yet

- Going through System Settings and Open Anyway to the end. The first popup is confirmed, the rest is not.
- A copy really downloaded from the internet, which macOS runs from a hidden place: finding it, throwing it away, and the popup about Downloads.
- Opening the download while an installed copy is open. macOS may just bring that one forward.
- Installing in the real `/Applications`, and replacing an app there that is open.
- The two settings. Only the order is tested, with pretend changes. `--rehearse-install` doesn't show their pages; `--install-snapshots` does.
- An Intel Mac, and macOS 15.

### Install Terminal Integration

The app menu item. It opens the same window as the first-launch question, with every checkbox showing what is set up now: tick to add, untick to remove, and Apply changes only what differs. It also offers the `finder-sucks` command. A copy outside Applications says to move it first.

- `finder-sucks` is `scripts/finder-sucks.sh`, copied into the app as `Contents/Resources/finder-sucks`. The command is a symlink to it at `/usr/local/bin/finder-sucks`, so updates keep it working and deleting the app leaves a dead link. It finds the app through the link (`${0:A}`), turns each path into a full path, and runs `open -a` on the app. Code: `TerminalCommand.swift`.
- A link is only replaced or removed when it points into some `Apple Finder Sucks.app`. A file, or a link anywhere else, is someone else's: the checkbox is gray and nothing touches it.
- When the folder isn't writable (the usual case; it belongs to root unless Homebrew for Intel owns it), the change runs through `osascript … with administrator privileges`, so macOS asks for the password in its own window. The command checks the link again as root before changing it. Its arguments go to AppleScript as `argv`, never as script text.
- Never at launch: a password window nobody asked for looks like an attack.
