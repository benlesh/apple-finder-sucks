# Security

Apple Finder Sucks can read, move, rename and delete your files, runs `git` in your folders, edits one line of your shell setup, and replaces itself when it updates. Security problems in any of that matter, so thank you for looking.

## Reporting a vulnerability

**Please don't open a public issue.** Report it privately instead:

1. Go to the repository's [Security tab](https://github.com/benlesh/apple-finder-sucks/security) and choose **Report a vulnerability** ([direct link](https://github.com/benlesh/apple-finder-sucks/security/advisories/new)).
2. Say what an attacker can do, on which version, and how to reproduce it. A proof of concept helps.

This is a one-person hobby project, so there's no bounty and no guaranteed response time. Reports are read, and real problems get fixed and released as soon as reasonably possible, with credit if you want it.

## Supported versions

Only the [latest release](https://github.com/benlesh/apple-finder-sucks/releases/latest). Fixes are not backported.

## What counts

Especially interesting:

- Anything that lets a folder, a file name or a Git repository you are only *looking at* run code, change files, or send data anywhere. Browsing a folder must never run its programs or Git hooks.
- Ways to make the app delete, move or overwrite something other than what the user chose, or skip the Trash.
- Ways to get the updater to install something that isn't an official release of this repository (see [docs/updates.md](docs/updates.md) for what it checks).
- Problems with the `open` shell function the app installs, or with the line it adds to `~/.zshrc` or your bash profile.
- Secrets or tokens (such as the `gh` sign-in used to look up pull requests) leaking out of the process.

Not in scope: macOS's own behavior (Gatekeeper, TCC prompts, Finder), the fact that releases are currently unsigned (known, see the README), and issues that need someone to already have full control of your Mac or your GitHub account.

## How the project protects itself

- Every code change runs the full test suite on macOS, plus CodeQL static analysis (the Swift part weekly), a gitleaks secret scan, and workflow linting (actionlint and zizmor).
- GitHub Actions are pinned to full commit SHAs and updated by Dependabot after a cooldown. Workflows get no permissions by default; only the release job can write, and only to releases.
- Outside pull requests are not accepted (see [Contributing](README.md#contributing)), so all code is written or reviewed by the maintainer.
