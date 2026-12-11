#!/usr/bin/env bash
# Shared smoke tests for GitHub-hosted macOS runners. Run from any directory.
set -euo pipefail
export HOMEBREW_NO_AUTO_UPDATE=1

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tap=andreasgriffin/bitcoin-safe
stable="${tap}/bitcoin-safe"
nightly="${tap}/bitcoin-safe-main"
cask="${tap}/bitcoin-safe-app"

prepare_tap() {
  # GitHub's Intel image has python.org symlinks that conflict with Homebrew's Python.
  # Remove only known versioned links to the preinstalled Python framework.
  local arch
  arch="$(uname -m)"
  if [[ "${arch}" == x86_64 ]]; then
    local python_bin version name link target
    python_bin="$(brew --prefix)/bin"
    for version in 3.12 3.14 3.15; do
      for name in "2to3-${version}" "idle${version}" "pip${version}" "pydoc${version}" "python${version}" "python${version}-config"; do
        link="${python_bin}/${name}"
        if [[ -L "${link}" ]]; then
          target="$(readlink "${link}")"
          case "${target}" in
            "/Library/Frameworks/Python.framework/Versions/${version}/bin/${name}" | "../../../Library/Frameworks/Python.framework/Versions/${version}/bin/${name}")
              echo "Removing conflicting Python symlink: ${link} -> ${target}"
              sudo -n rm -- "${link}"
              ;;
            *) ;;
          esac
        fi
      done
    done

    # Poetry currently depends on CMake only to build rapidfuzz. The Intel
    # GitHub runner already has a usable CMake installation, but Homebrew
    # otherwise upgrades it and compiles the newer version from source on
    # this Tier 3 runner. Pin only the runner-provided copy for this job.
    if [[ "${GITHUB_ACTIONS:-}" == "true" ]] && brew list --versions cmake >/dev/null 2>&1; then
      echo "Keeping the preinstalled CMake version on the Intel GitHub runner:"
      brew list --versions cmake
      brew pin cmake
    fi
  fi

  brew tap "${tap}"
  local tap_path
  tap_path="$(brew --repository "${tap}")"
  # Test the workflow checkout, including any proposed release formula written
  # there by the discovery job, rather than the remote tap's current recipes.
  mkdir -p "${tap_path}/Formula" "${tap_path}/Casks" "${tap_path}/scripts" "${tap_path}/.github/workflows"
  cp "${repo_root}/Formula/bitcoin-safe.rb" "${tap_path}/Formula/bitcoin-safe.rb"
  cp "${repo_root}/Formula/bitcoin-safe-main.rb" "${tap_path}/Formula/bitcoin-safe-main.rb"
  cp "${repo_root}/Casks/bitcoin-safe-app.rb" "${tap_path}/Casks/bitcoin-safe-app.rb"
  # brew style scans the installed tap, not the workflow checkout.
  cp "${repo_root}/scripts/ci_macos.sh" "${tap_path}/scripts/ci_macos.sh"
  cp "${repo_root}/.github/workflows/"*.yml "${tap_path}/.github/workflows/"
  brew trust --tap "${tap}"
  ruby -c "${tap_path}/Formula/bitcoin-safe.rb"
  ruby -c "${tap_path}/Formula/bitcoin-safe-main.rb"
  ruby -c "${tap_path}/Casks/bitcoin-safe-app.rb"
}

test_launcher() {
  local appdir app expected_sha actual_sha
  appdir="${RUNNER_TEMP:?}/BitcoinSafeApps"
  mkdir -p "${appdir}"
  # The cask must install the source formula as a dependency on a clean runner.
  brew install --cask --appdir="${appdir}" "${cask}"
  brew list --versions "${stable}"
  app="${appdir}/Bitcoin Safe (Homebrew).app"
  test -x "${app}/Contents/MacOS/bitcoin-safe"
  /usr/bin/plutil -lint "${app}/Contents/Info.plist"
  # Keep the icon checksum in the cask as the single source of truth.
  expected_sha="$(sed -nE 's/^  sha256 "([0-9a-f]{64})"$/\1/p' "${repo_root}/Casks/bitcoin-safe-app.rb")"
  test "${#expected_sha}" -eq 64
  actual_sha="$(/usr/bin/shasum -a 256 "${app}/Contents/Resources/icon.icns" | cut -d ' ' -f 1)"
  test "${actual_sha}" = "${expected_sha}"
  /bin/sh -n "${app}/Contents/MacOS/bitcoin-safe"
  "${app}/Contents/MacOS/bitcoin-safe" --help >"${RUNNER_TEMP}/bitcoin-safe-help.txt"
  grep -q -- '--network' "${RUNNER_TEMP}/bitcoin-safe-help.txt"
  brew test "${stable}"
  # Explicitly test removing only the launcher, not unused dependencies.
  HOMEBREW_NO_AUTOREMOVE=1 brew uninstall --cask "${cask}"
  test ! -e "${app}"
  brew list --versions "${stable}"
}

test_main() {
  brew install --build-from-source "${nightly}"
  brew test "${nightly}"
}

case "${1:-}" in
  setup) prepare_tap ;;
  launcher) test_launcher ;;
  main) test_main ;;
  *)
    echo "Usage: ${0} {setup|launcher|main}" >&2
    exit 2
    ;;
esac
