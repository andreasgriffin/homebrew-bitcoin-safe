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

### macOS 26.0–26.2

Older tap revisions can fail in `ensurepip` with a missing
`_XML_SetAllocTrackerActivationThreshold` symbol. [Homebrew traced this to
the SDK and system Expat mismatch](https://github.com/Homebrew/homebrew-core/issues/277330).
Run `brew update` and retry the installation. For an existing installation,
upgrade the formula as described below. If installation still fails, update
macOS or use the [standalone DMG](https://bitcoin-safe.org/). There is no
need to rebuild shared Python installations for this tap.

Both formulae install a checksum-pinned [standalone CPython](https://github.com/astral-sh/python-build-standalone)
inside each keg. It bundles Expat and OpenSSL. The build installs Poetry
temporarily from wheels checked against the source archive's `poetry.lock`.
Homebrew still manages GnuPG, libusb and their dependencies. Review the
transaction with `brew install --dry-run andreasgriffin/bitcoin-safe/bitcoin-safe`
if other software relies on shared libraries.

Maintainers should update both architectures' CPython URLs and SHA-256 values
in both formulae for security releases and bump the formula revisions.
The source lockfile must include Poetry in the dev group and wheel hashes
for its dependencies on both architectures.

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

Neither recipe deletes wallet data. The launcher uses the existing `icon.icns` from a fixed upstream commit with a verified SHA-256; Homebrew builds the small shell-based app bundle locally. No new release assets or quarantine-removal steps are required. macOS may request permission for features such as camera or Bluetooth access. The **Validate Bitcoin-Safe tap** workflow checks install, icon, command forwarding and uninstall on ARM and Intel; it checks GUI startup but does not exercise device permissions. The running process may appear as Python because the launcher starts the interpreter.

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

## Main branch development builds

To install the latest tested snapshot of the upstream `main` branch alongside the
stable installation:

```sh
brew install andreasgriffin/bitcoin-safe/bitcoin-safe-main
bitcoin-safe-main
```

To install the main-branch build with a Finder/Dock launcher instead:

```sh
brew install --cask andreasgriffin/bitcoin-safe/bitcoin-safe-main-app
```

This installs the main-branch formula as a dependency and creates **Bitcoin Safe (Main).app** in Applications. Open it from Finder or pin it to the Dock. It is separate from the stable **Bitcoin Safe (Homebrew).app** and the standalone DMG app.

The formula was previously named `bitcoin-safe-nightly`. If you installed the
old formula, uninstall it before updating the tap and installing `bitcoin-safe-main`.
The virtual environment contains absolute paths, so reinstall rather than moving
an existing keg. Wallet/configuration data is outside the keg.

Update or uninstall the main-branch formula independently:

```sh
brew update
brew upgrade andreasgriffin/bitcoin-safe/bitcoin-safe-main
brew uninstall andreasgriffin/bitcoin-safe/bitcoin-safe-main
```

The existing graphical Cask still launches the stable formula. The nightly
formula uses a different executable and keg, but Bitcoin-Safe itself uses the
same wallet/configuration directories. Back up your wallets before testing;
nightly builds may contain bugs or incompatible data migrations. Avoid running
both versions against the same data simultaneously.

The hourly **Sync Bitcoin-Safe release** workflow also checks `main` for nightly
updates, independently of stable releases. It pins the full commit SHA and
archive SHA-256, reads the source version, increments `revision` when the
version is unchanged, and advances `version_scheme` conservatively for version
changes/rollbacks. No new commit means no scheduled rebuild. Manually running
the workflow also tests the current main-branch formula if there is no new commit.
To force a new Homebrew revision even when upstream main is unchanged, select
**Run workflow** in Actions and enable `force_nightly`. The pinned archive is
rechecked and the revision is published only after the existing required tests
pass. The stable channel and hourly synchronization behavior are unchanged.
Apple Silicon smoke tests must pass before publishing a new snapshot; Intel
nightly tests are advisory. If a required test fails, `main` moves during testing,
or a conflicting tap edit occurs, the previous snapshot remains available and
the next workflow run tries again. GitHub scheduling may be delayed. These are
not full GUI or wallet tests.

Maintainers can preview or prepare a nightly update locally (Python 3.11+):

```sh
python3 scripts/sync_release.py --nightly --dry-run
# Preview a forced rebuild of the main formula:
python3 scripts/sync_release.py --nightly --force --dry-run
python3 scripts/sync_release.py --nightly
git diff -- Formula/bitcoin-safe-main.rb
```

Keep the install/test recipes in both formulas in sync when making packaging
changes. A unit test enforces this consistency. The version/source fields are maintained separately. The nightly
launcher additionally exports `BITCOIN_SAFE_HOMEBREW_FORMULA` with its fully
qualified formula name for package-aware update instructions.

## Automatic release synchronization

The **Sync Bitcoin-Safe release** workflow checks hourly (minute 17 UTC; GitHub can
delay scheduled runs) and can be triggered manually from Actions. It requires GitHub
Actions to be enabled and the repository's rules to permit the workflow's `GITHUB_TOKEN`
to push to `main`. No PAT or external secret is needed. The stable and nightly jobs only write their respective formulas.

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
- Install the proposed stable formula through the Cask, run formula smoke tests,
  and check the launcher and its uninstall on macOS ARM64 and Intel before pushing.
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

## Pull request validation

**Validate Bitcoin-Safe tap** runs on every PR targeting `main`, pushes to `main`,
merge-queue checks and manual dispatch. The following job checks should be
required for PR merges:

- `Static checks`
- `macOS installation (macos-15)`
- `macOS installation (macos-15-intel)`
- `macOS installation (macos-26)`

All three macOS jobs require the stable Cask installation, formula smoke tests,
launcher checks and launcher removal to pass. Apple Silicon runs the full
dependency installation and `brew test`. Intel CI skips Homebrew dependencies
to avoid lengthy source builds and runs the runtime, package, QR and CLI
checks directly. It does not verify GnuPG or libusb installation. The main-branch formula smoke test
is required on Apple Silicon and advisory on Intel, matching release synchronization.
Homebrew recipe and workflow style, ShellCheck and shell formatting are required
on Apple Silicon. Shell formatting uses explicit shfmt options (without
`--block-next-line`, whose function-brace behavior differs between shfmt versions).
To format shell scripts locally, run
`shfmt --write --language-dialect bash --indent 2 --case-indent scripts/*.sh`.
Formula and cask audits remain advisory. The cask audit excludes only `sha256_no_check_if_unversioned` because
the icon URL is pinned to an upstream commit; its SHA-256 verification is retained.

The hosted macOS 26 image advances with GitHub's updates. It does not
guarantee coverage of 26.1. Each formula test checks that the private
interpreter is in use and that `pyexpat` does not link to system Expat.

The macOS checks share `scripts/ci_macos.sh` with the release synchronization
workflow. They test the recipes from the workflow checkout, including any
proposed release formula, with read-only permissions and no persisted checkout
credentials.

Do not enforce the scheduled sync jobs as required PR checks. Note that requiring
PRs or successful checks on `main` also affects direct pushes: the existing
release publisher uses `GITHUB_TOKEN` and must be permitted to push by the
repository's rules. If it cannot be narrowly exempted, change the publisher to
use PRs or a dedicated, authorized GitHub App before enforcing those rules.
