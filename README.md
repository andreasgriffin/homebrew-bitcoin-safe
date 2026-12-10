# Bitcoin-Safe Homebrew tap

Experimental macOS source installation:

```sh
brew install andreasgriffin/bitcoin-safe/bitcoin-safe
bitcoin-safe
brew update
brew upgrade andreasgriffin/bitcoin-safe/bitcoin-safe
```

Homebrew must already be installed. This tap uses a private Python virtual environment
and Bitcoin-Safe's Poetry lockfile. Application data is outside the keg; back up wallets
before upgrades or downgrades. Local GUI, permission, hardware-wallet and wallet-format
compatibility tests are still needed. Python installation is not Apple notarization.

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
