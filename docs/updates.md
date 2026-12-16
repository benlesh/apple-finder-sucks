# Updates

"Check for Updates…" in the app menu asks GitHub for the latest release of `benlesh/apple-finder-sucks`. If it is newer, the window shows the release notes and an Update button. Update downloads it, checks it, swaps the app and restarts it.

The installed app also checks by itself, quietly: 30 seconds after it opens, then once a day while it runs. It sends GitHub the ETag of the last answer, so an unchanged answer doesn't count against the 60 requests an hour GitHub allows without signing in. The download button at the end of the toolbar is always there, plain: clicking it checks, like "Check for Updates…". When there is a newer version, it turns highlighted and opens the offer. Nothing else happens: no window pops up, a failed check shows nothing, and nothing is downloaded until the user presses Update. It stays highlighted until the user presses Update or "Skip This Version": "Not Now" and closing the window leave it there, and so does a later check that fails. A check that finds an even newer version offers that one instead. "Skip This Version" stops highlighting it for that version; "Check for Updates…" still offers it. Settings > General turns the automatic check off. Test runs and builds run from the project never check.

## Releasing a version

1. In a pull request, raise `version` in `Sources/FilesApp/AppInfo.swift`. It is the only place. The About window, the app bundle and the updater all use it.
2. Merge it.

That's all. On every merge to `main`, GitHub Actions (`.github/workflows/release.yml`) looks at the version. If `v<version>` isn't released yet, it runs `scripts/release.sh --publish`: the tests, a build for Apple and Intel chips, signing and notarizing when set up (below), and the GitHub release `v<version>` with `Apple-Finder-Sucks-<version>.zip`. It makes the tag itself. Merges that don't change the version release nothing. A version lower than the last release is refused.

If a release fails, fix it and merge again, or press "Run workflow" on the Release workflow's page. A pull request that changes the code, the workflow or the build scripts gets a trial build (the tests and the app), kept for a week under the run's artifacts and never published.

`scripts/release.sh --publish` still works from your Mac, with the same checks. Without `--publish` it only makes the .zip.

GitHub writes the release notes from the merged pull requests. Edit them on the release page; the app shows whatever is there. Drafts and pre-releases are not offered to anyone.

**The repository must be public.** The app asks without signing in, so while the repository is private GitHub says there are no releases.

The same .zip is what people download the first time. The app in it installs itself ([installer.md](installer.md)).

## What is checked before anything is replaced

- The release's download and page are on `https://github.com`. Anything else is refused (debug builds with `FILES_UPDATE_FEED` excepted).
- The download matches the SHA-256 that GitHub lists for it.
- It holds one app, with the same bundle identifier, the promised version, and a macOS requirement this Mac meets.
- Its code signature is intact. If the running app is signed by a developer team, or `AppInfo.developerTeam` names one, the new one must be signed with a Developer ID Application certificate from that team, for this bundle identifier. The signature is checked again right before the swap.
- Links in the release notes only open web pages.

Until the app has a developer signature, the trust rests on GitHub: whoever can publish a release there can update every copy. Once a signed version is installed, or a version that has `AppInfo.developerTeam` set, only updates from that developer team are accepted.

The bundle identifier is `com.benlesh.apple-finder-sucks`. Changing it stops older copies from updating. Copies from before December 2026 have `dev.local.apple-finder-sucks`, so they can't update and are reinstalled once by hand; the new copy brings their settings across.

## Signing and notarizing in GitHub Actions

The workflow signs with a Developer ID and notarizes as soon as these repository secrets exist. Without them it publishes unsigned builds.

Getting them, once:

1. Join the Apple Developer Program at [developer.apple.com/programs/enroll](https://developer.apple.com/programs/enroll/) ($99 a year). Approval can take a day or two.
2. In Xcode, Settings > Accounts, add the Apple ID, select the team, Manage Certificates, + > Developer ID Application. The certificate and its private key land in your login keychain.
3. In Keychain Access, under My Certificates, right-click "Developer ID Application: …" > Export, as .p12 with a password. Then `base64 -i Certificates.p12 | pbcopy`, and delete the .p12 file.
4. In [App Store Connect > Users and Access > Integrations > App Store Connect API](https://appstoreconnect.apple.com/access/integrations/api), generate a team key with the Developer role. Download the .p8 (only possible once) and note its Key ID and the Issuer ID.
5. In the repository's Settings > Secrets and variables > Actions, add the five secrets below.

The next release is then signed with the hardened runtime, notarized, and stapled, so macOS opens the first download without warnings. The run's summary says whether it was signed. Copies already installed take it like any other update, and from then on only accept updates signed by the same team. If only some of the secrets are set, the release fails and names the missing one. If Apple refuses to notarize, the log shows Apple's reasons.

After the first signed release, set `developerTeam` in `Sources/FilesApp/AppInfo.swift` to the Team ID (10 characters, on [developer.apple.com/account](https://developer.apple.com/account) under Membership details; it isn't secret). From then on even unsigned copies built from that version only take signed updates from that team, and `scripts/release.sh --publish` refuses to publish a release that is unsigned or signed by another team.

Signing on your own Mac instead: `SIGN_ID="Developer ID Application: …" NOTARY_PROFILE=<profile> scripts/release.sh`, after `xcrun notarytool store-credentials <profile>`.

| Secret | What it is |
|---|---|
| `DEVELOPER_ID_P12` | The "Developer ID Application" certificate with its private key, exported from Keychain Access as .p12, then `base64 -i cert.p12 \| pbcopy` |
| `DEVELOPER_ID_P12_PASSWORD` | The password chosen when exporting it |
| `NOTARY_KEY_P8` | The contents of an App Store Connect API key file (`AuthKey_….p8`), role Developer |
| `NOTARY_KEY_ID` | That key's ID |
| `NOTARY_ISSUER` | The Issuer ID shown above the list of keys |

## The project's own certificate, without a Developer ID

Ben, December 11, 2026: no paid Apple account, but privacy grants must survive updates. An ad-hoc signature pins macOS's privacy grants (Full Disk Access, Desktop, Documents, Downloads, Media Library) to one exact build, so after each update macOS stops applying them: the switch in System Settings still looks on, and the app is refused or asked again. Signed with one self-made certificate instead, the app's identity is "this bundle ID and this certificate", the same in every version, so grants carry over.

When `DEVELOPER_ID_P12` isn't set and these two are, the release is signed with that certificate and not notarized. macOS still warns about the first download, as before. Installed copies signed this way only take updates signed with the same certificate (`Updater.swift`, `ownCertificateRequirement`). The first such release is taken by ad-hoc copies like any other update; grant Full Disk Access once more after it, and that is the last time.

| Secret | What it is |
|---|---|
| `SELF_SIGN_P12` | The certificate and its private key as .p12, base64 |
| `SELF_SIGN_P12_PASSWORD` | The .p12's password |

Making it, once, on a Mac (no Apple account needed). The certificate needs the code-signing extended key usage:

```sh
cd "$(mktemp -d)"
# macOS's own /usr/bin/openssl (LibreSSL): its .p12 files import with `security import`; OpenSSL 3's need -legacy.
printf '%s\n' '[req]' 'distinguished_name=dn' 'x509_extensions=ext' 'prompt=no' '[dn]' 'CN=Apple Finder Sucks release signing' \
  '[ext]' 'keyUsage=critical,digitalSignature' 'extendedKeyUsage=critical,codeSigning' 'basicConstraints=critical,CA:false' > cert.cnf
/usr/bin/openssl req -x509 -newkey rsa:3072 -sha256 -days 7300 -nodes -config cert.cnf -keyout key.pem -out cert.pem
pass=$(/usr/bin/openssl rand -base64 24)
/usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -name "Apple Finder Sucks release signing" -passout "pass:$pass" -out cert.p12
base64 -i cert.p12 | gh secret set SELF_SIGN_P12 -R benlesh/apple-finder-sucks
printf %s "$pass" | gh secret set SELF_SIGN_P12_PASSWORD -R benlesh/apple-finder-sucks
```

Keep a copy of `cert.p12` and its password somewhere safe (a password manager), then delete the folder. If the certificate is ever lost, a new one works for new installs, but installed copies refuse updates signed with it: they would have to download the new version by hand once.

## Limits

- The app must be in a folder the user may change, and not running from the place macOS puts a freshly downloaded app. It says so otherwise.
- Until releases are notarized, the first download from a browser is stopped by macOS. Updates are not, because the app downloads them itself.
- Signed ad hoc (no certificate at all), macOS stops applying privacy grants such as Full Disk Access after each update. The project's own certificate fixes that.

## Code

`UpdateMachine` decides, `Release.swift` reads GitHub's answer and compares versions, `Updater.swift` does the work, `UpdateView.swift` is the window. To try it with a made-up release, use a debug build and set `FILES_UPDATE_FEED` to the address of a file in the shape of GitHub's answer.
