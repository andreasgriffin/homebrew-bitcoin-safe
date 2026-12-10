# Bitcoin-Safe Homebrew tap

## Install Bitcoin-Safe

macOS installation with a Finder/Dock launcher (Homebrew must already be installed and up to date):

```sh
brew install --cask andreasgriffin/bitcoin-safe/bitcoin-safe-app
```

This installs the source-based formula as a dependency and creates **Bitcoin Safe (Homebrew).app** in Applications. The distinct name prevents a collision with the standalone DMG app, **Bitcoin Safe.app**. To use a user-owned Applications directory instead:

```sh
brew install --cask --appdir="$HOME/Applications" andreasgriffin/bitcoin-safe/bitcoin-safe-app
```

## Start Bitcoin-Safe

**Option 1 — Graphical icon:** Open your Applications folder and double-click **Bitcoin Safe (Homebrew)**. You can also pin the icon to the Dock.

**Option 2 — Terminal:**

```sh
bitcoin-safe
```

## Update and uninstall

Update the application with `brew update` followed by `brew upgrade andreasgriffin/bitcoin-safe/bitcoin-safe` (or `brew upgrade` for all packages). The launcher always uses Homebrew's `opt/bitcoin-safe` path, so formula upgrades and rollbacks do not require a launcher update. The Cask version is the launcher version, not the wallet version.

To remove the launcher and, optionally, the underlying application:

```sh
brew uninstall --cask andreasgriffin/bitcoin-safe/bitcoin-safe-app
brew uninstall andreasgriffin/bitcoin-safe/bitcoin-safe
```

Neither recipe deletes wallet data. The launcher uses the existing `icon.icns` from a fixed upstream commit with a verified SHA-256; Homebrew builds the small shell-based app bundle locally. No new release assets or quarantine-removal steps are required. macOS may request permission for features such as camera or Bluetooth access. The **Test Bitcoin-Safe launcher** workflow checks install, icon, command forwarding and uninstall on ARM and Intel; it does not test the graphical interface or device permissions.

## Terminal-only installation

To install without the graphical launcher:

```sh
brew install andreasgriffin/bitcoin-safe/bitcoin-safe
bitcoin-safe
brew update
brew upgrade andreasgriffin/bitcoin-safe/bitcoin-safe
```

Homebrew must already be installed. This tap uses a private Python virtual environment
and Bitcoin-Safe's Poetry lockfile. Application data is outside the keg; back up wallets
before upgrades or downgrades. Python installation is not Apple notarization. Hardware-wallet compatibility, device
permissions and wallet-format compatibility across upgrades and rollbacks require
separate testing.

## Automatic release synchronization

The **Sync Bitcoin-Safe release** workflow checks hourly (minute 17 UTC; GitHub can
delay scheduled runs) and can be triggered manually from Actions. It requires GitHub
Actions to be enabled and the repository's rules to permit the workflow's `GITHUB_TOKEN`
to push to `main`. No PAT or external secret is needed. The workflow only writes the formula.

- Minimum supported stable release: **2.5.0**.
- Follow only the upstream GitHub **Latest** stable release, even if its version is lower
  than the last tracked version. Ignore prereleases (including betas and release
  candidates), drafts, unpublished releases and prerelease-looking tags even if mislabeled
  as stable. Merely creating a Git tag is not enough. No fallback to prereleases.
- Until an eligible release exists, retain the initial development commit. If an already
  tracked release is withdrawn and no eligible alternative remains, fail the workflow
  and leave the formula unchanged for manual review (disable the formula if necessary).
- Resolve tags to commit SHAs, download source archives and calculate SHA-256. No PyPI
  publication or additional release artifacts are needed. Same-version retags are rejected
  rather than silently replacing a release; publish a new version instead.
- Run the formula's installation and smoke tests on macOS ARM64 and Intel before pushing.
  If either fails, leave the previous formula in place. If the upstream selection or tap
  changes during testing, abort the push and retry on the next run. This is not a full
  wallet or GUI test, and failed tests can delay a rollback.
- Use Homebrew `version_scheme` for rollbacks and the initial development-to-stable transition so that the new
  formula is considered newer even when its application version is lower. Never reset the
  scheme. Homebrew may replace the installed app during `brew upgrade`; database/config
  migration compatibility is a separate issue and users should have backups.

To inspect the logic locally (Python 3.10+):

```sh
python3 -m unittest discover -s tests -v
python3 scripts/sync_release.py
git diff -- Formula/bitcoin-safe.rb
```

The script modifies the formula locally only if it detects a candidate. The workflow
publishes after the macOS tests. No automatic source execution occurs in the write-enabled
job. The macOS test job has read-only permissions.

References: https://docs.github.com/en/rest/releases/releases#get-the-latest-release and
https://docs.brew.sh/Formula-Cookbook (version schemes).
