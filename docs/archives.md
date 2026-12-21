# Archives

Ben asked for this on December 21, 2026: extract zip, RAR, 7z and the like without downloading a tool, and compress files, folders or several of them.

## What works

| | Extract | Compress |
|---|---|---|
| zip | Yes, with a password too (ZipCrypto and AES) | Yes, the default |
| 7z | Yes, without a password | Yes |
| RAR (4 and 5) | Yes, without a password | No. Only RAR's own maker allows that |
| tar, tar.gz, tar.bz2, tar.xz, tgz, tbz, txz | Yes | tar.gz |
| gz, bz2, xz of one file | Yes | No |
| cab, lha, cpio | Yes | No |

Not possible with what macOS has: RAR and 7z with a password, archives split into parts (`.part1.rar`, `.r00`, `.z01`), and zst. The app says so instead of failing oddly. Doing those means shipping another program, such as 7-Zip, inside the app.

## How

- **`/usr/bin/bsdtar` does the work** (`ArchiveTool.swift`), and `gunzip` for single files. They come with macOS. They run as programs of their own, so a broken archive can crash them but not the app.
- **Nothing half done is ever visible.** Work happens in a temporary folder on the same drive, and the result is moved into place under the first free name. After an error, a wrong password or Stop, that folder is deleted.
- **bsdtar refuses names that lead out of the folder**, with `..` or through a link inside the archive. The app then extracts nothing.
- **What comes out of a downloaded archive is marked as downloaded too**, so macOS still checks apps in it.
- **Passwords go in through the tool's input**, never its arguments, which other programs can see. bsdtar asks again up to 10,000 times when one is wrong, so it is stopped at the second question.
- **Progress** comes from sending bsdtar SIGINFO (Control-T in a terminal), which it answers with the bytes done so far.
- **New archives leave out `.DS_Store`, Finder tags and other Mac-only details**, which show up as extra files on other systems. Extracting keeps them if an archive has them.
- Double-clicking an archive extracts it, as in Finder. Disk images still open in macOS.
- One archive with several items makes a folder named after the archive. Search results from different folders keep enough of their folders to stay apart.
