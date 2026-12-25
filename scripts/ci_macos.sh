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
  sw_vers
  brew tap "${tap}"
  local tap_path
  tap_path="$(brew --repository "${tap}")"
  # Test the workflow checkout, including any proposed release formula written
  # there by the discovery job, rather than the remote tap's current recipes.
  mkdir -p "${tap_path}/Formula" "${tap_path}/Casks" "${tap_path}/scripts" "${tap_path}/.github/workflows"
  cp "${repo_root}/Formula/bitcoin-safe.rb" "${tap_path}/Formula/bitcoin-safe.rb"
  cp "${repo_root}/Formula/bitcoin-safe-main.rb" "${tap_path}/Formula/bitcoin-safe-main.rb"
  cp "${repo_root}/Casks/bitcoin-safe-app.rb" "${tap_path}/Casks/bitcoin-safe-app.rb"
  cp "${repo_root}/Casks/bitcoin-safe-main-app.rb" "${tap_path}/Casks/bitcoin-safe-main-app.rb"
  # brew style scans the installed tap, not the workflow checkout.
  cp "${repo_root}/scripts/ci_macos.sh" "${tap_path}/scripts/ci_macos.sh"
  cp "${repo_root}/.github/workflows/"*.yml "${tap_path}/.github/workflows/"
  brew trust --tap "${tap}"
  ruby -c "${tap_path}/Formula/bitcoin-safe.rb"
  ruby -c "${tap_path}/Formula/bitcoin-safe-main.rb"
  ruby -c "${tap_path}/Casks/bitcoin-safe-app.rb"
}

test_gui_startup() {
  local app gui_home gui_log gui_output gui_pid attempt
  app="${1:?usage: test_gui_startup <app-path>}"
  gui_home="${RUNNER_TEMP:?}/BitcoinSafeGuiHome"
  gui_log="${gui_home}/Library/Application Support/bitcoin_safe/bitcoin_safe.log"
  gui_output="${RUNNER_TEMP}/bitcoin-safe-gui-startup.txt"

  # Use an isolated HOME so the smoke test cannot read or modify real wallet data.
  mkdir -p "${gui_home}/Library/Application Support/bitcoin_safe"
  rm -f "${gui_log}" "${gui_output}"

  echo "Launching the Homebrew app and waiting for mainwindow showevent..."
  HOME="${gui_home}" BITCOIN_SAFE_QR_PACKAGING_CHECK=1 \
    "${app}/Contents/MacOS/bitcoin-safe" >"${gui_output}" 2>&1 &
  gui_pid=$!

  for attempt in {1..60}; do
    if grep -q "mainwindow showevent" "${gui_log}" 2>/dev/null; then
      if ! grep -q "zxingcpp could be loaded successfully and decoded a QR code" "${gui_log}"; then
        echo "The GUI opened, but the QR packaging check did not complete." >&2
        cat "${gui_output}" >&2 || true
        cat "${gui_log}" >&2 || true
        kill "${gui_pid}" 2>/dev/null || true
        wait "${gui_pid}" 2>/dev/null || true
        return 1
      fi

      echo "Found mainwindow showevent and successful QR packaging check."
      kill "${gui_pid}" 2>/dev/null || true
      wait "${gui_pid}" 2>/dev/null || true
      return 0
    fi

    if ! kill -0 "${gui_pid}" 2>/dev/null; then
      echo "Bitcoin-Safe exited before mainwindow showevent was logged." >&2
      cat "${gui_output}" >&2 || true
      cat "${gui_log}" >&2 || true
      wait "${gui_pid}" 2>/dev/null || true
      return 1
    fi
    sleep 1
  done

  echo "Timed out after ${attempt} seconds waiting for mainwindow showevent." >&2
  cat "${gui_output}" >&2 || true
  cat "${gui_log}" >&2 || true
  kill "${gui_pid}" 2>/dev/null || true
  wait "${gui_pid}" 2>/dev/null || true
  return 1
}

# Intel runners can spend the entire job compiling GnuPG dependencies.
# Exercise the private runtime and locked packages directly on these runners.
test_intel_formula() {
  local runtime
  runtime="$(brew --prefix "${1}")/libexec"
  echo "Checking Intel Python runtime and packages for ${1}"
  "${runtime}/venv/bin/python" -I -m pip check
  "${runtime}/venv/bin/python" -I -c '
import pathlib, pyexpat, ssl, subprocess, sys
assert pathlib.Path(sys.base_prefix).resolve() == pathlib.Path(sys.argv[1]).resolve()
links = subprocess.check_output(["/usr/bin/otool", "-L", pyexpat.__file__], text=True)
assert "/usr/lib/libexpat" not in links, links
from bitcoin_safe.dynamic_lib_load import check_qr_packaging
import bdkpython, hwilib, pysequoia
from PyQt6 import QtCore, QtWidgets, QtCharts
check_qr_packaging()
' "${runtime}/python"
}

check_help() {
  local output
  output="${RUNNER_TEMP:?}/bitcoin-safe-help.txt"
  echo "Checking ${1} --help (120 second timeout)"
  /usr/bin/perl -e 'alarm 120; exec @ARGV or die $!' -- "${1}" --help >"${output}"
  grep -q -- '--network' "${output}"
  echo "Help output includes --network."
}

test_launcher() (
  local appdir app expected_sha actual_sha sha_output arch
  appdir="${RUNNER_TEMP:?}/BitcoinSafeApps"
  mkdir -p "${appdir}"
  arch="$(uname -m)"
  if [[ "${arch}" == "x86_64" ]]; then
    time brew install --ignore-dependencies "${stable}"
  fi
  time brew install --cask --appdir="${appdir}" "${cask}" | tee "${RUNNER_TEMP}/bitcoin-safe-install.log"
  grep -Fq 'Start Bitcoin Safe (Homebrew)' "${RUNNER_TEMP}/bitcoin-safe-install.log"
  brew list --versions "${stable}"
  app="${appdir}/Bitcoin Safe (Homebrew).app"
  test -x "${app}/Contents/MacOS/bitcoin-safe"
  /usr/bin/plutil -lint "${app}/Contents/Info.plist"
  # Keep the icon checksum in the cask as the single source of truth.
  expected_sha="$(sed -nE 's/^  sha256 "([0-9a-f]{64})"$/\1/p' "${repo_root}/Casks/bitcoin-safe-app.rb")"
  test "${#expected_sha}" -eq 64
  sha_output="$(/usr/bin/shasum -a 256 "${app}/Contents/Resources/icon.icns")"
  actual_sha="${sha_output%% *}"
  test "${actual_sha}" = "${expected_sha}"
  /bin/sh -n "${app}/Contents/MacOS/bitcoin-safe"
  check_help "${app}/Contents/MacOS/bitcoin-safe"
  if [[ "${arch}" == "x86_64" ]]; then
    test_intel_formula "${stable}"
  else
    brew test "${stable}"
  fi
  test_gui_startup "${app}"
  # Explicitly test removing only the launcher, not unused dependencies.
  HOMEBREW_NO_AUTOREMOVE=1 brew uninstall --cask "${cask}"
  test ! -e "${app}"
  brew list --versions "${stable}"
)

test_main() (
  local arch formula_prefix
  arch="$(uname -m)"
  if [[ "${arch}" == "x86_64" ]]; then
    brew install --ignore-dependencies "${nightly}"
    test_intel_formula "${nightly}"
    formula_prefix="$(brew --prefix "${nightly}")"
    check_help "${formula_prefix}/bin/bitcoin-safe-main"
  else
    brew install --build-from-source "${nightly}"
    brew test "${nightly}"
  fi
)

case "${1:-}" in
  setup) prepare_tap ;;
  launcher) test_launcher ;;
  main) test_main ;;
  *)
    echo "Usage: ${0} {setup|launcher|main}" >&2
    exit 2
    ;;
esac
