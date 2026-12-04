# Updates

"Check for Updates…" in the app menu asks GitHub for the latest release of `benlesh/apple-finder-sucks`. If it is newer, the window shows the release notes and an Update button. Update downloads it, checks it, swaps the app and restarts it. The app never checks by itself.

## Releasing a version

1. Change `version` in `Sources/FilesApp/AppInfo.swift`. It is the only place. The About window, the app bundle and the updater all use it.
2. Commit and push to `main`.
3. Run `scripts/release.sh --publish`. It runs the tests, builds for Apple and Intel chips, and creates the GitHub release `v<version>` with `Apple-Finder-Sucks-<version>.zip`. Without `--publish` it only makes the .zip.

GitHub writes the release notes from the merged pull requests. Edit them on the release page; the app shows whatever is there. Drafts and pre-releases are not offered to anyone.

**The repository must be public.** The app asks without signing in, so while the repository is private GitHub says there are no releases.

The same .zip is what people download the first time. The app in it installs itself ([installer.md](installer.md)).

## What is checked before anything is replaced

- The download matches the SHA-256 that GitHub lists for it.
- It holds one app, with the same bundle identifier, the promised version, and a macOS requirement this Mac meets.
- Its code signature is intact. If the running app is signed by a developer team, the new one must be from the same team.

Today the app has no developer signature, so the trust rests on GitHub: whoever can publish a release there can update every copy. Changing the bundle identifier stops older copies from updating.

## Limits

- The app must be in a folder the user may change, and not running from the place macOS puts a freshly downloaded app. It says so otherwise.
- The first download from a browser is still stopped by macOS until the app is notarized. Updates are not, because the app downloads them itself.
- Without a developer signature, macOS may ask for permissions such as Accessibility again after each update.

## Code

`UpdateMachine` decides, `Release.swift` reads GitHub's answer and compares versions, `Updater.swift` does the work, `UpdateView.swift` is the window. To try it with a made-up release, use a debug build and set `FILES_UPDATE_FEED` to the address of a file in the shape of GitHub's answer.
