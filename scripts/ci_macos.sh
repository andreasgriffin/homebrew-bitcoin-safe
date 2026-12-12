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

    # Do not pin CMake: Poetry requires the current Homebrew version as a
    # build dependency, and Homebrew rejects installs with an outdated pin.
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

remove_ci_link() {
  local target
  if target="$(readlink "$1" 2>/dev/null)" && [[ "${target}" == "$2" ]]; then
    rm -f "$1"
  fi
}

# Call from a subshell so the Python link is removed after all tests, even on failure.
install_intel_formula() {
  # Use the runner's Python if Homebrew Python is absent. Keep this
  # link through the remaining tests because the app venv needs it.
  local brew_prefix
  brew_prefix="$(brew --prefix)"
  # The EXIT trap needs these values after this helper returns.
  python_framework="/Library/Frameworks/Python.framework/Versions/3.12"
  python_opt="${brew_prefix}/opt/python@3.12"
  if [[ ! -x "${python_opt}/bin/python3.12" ]]; then
    if [[ -e "${python_opt}" || -L "${python_opt}" || ! -x "${python_framework}/bin/python3.12" ]]; then
      echo "Cannot safely provide Python 3.12 at ${python_opt}" >&2
      return 1
    fi
    ln -s "${python_framework}" "${python_opt}"
    trap 'remove_ci_link "${python_opt}" "${python_framework}"' EXIT
  fi

  (
    # Pin the wheel-based CLI independently of Homebrew's latest version.
    local poetry_keg poetry_opt
    poetry_opt="${brew_prefix}/opt/poetry"
    if [[ -e "${poetry_opt}" || -L "${poetry_opt}" ]]; then
      echo "Refusing to overwrite ${poetry_opt}" >&2
      exit 1
    fi
    poetry_keg="$(mktemp -d "${brew_prefix}/Cellar/poetry-ci.XXXXXXXX")"
    trap 'remove_ci_link "${poetry_opt}" "${poetry_keg}"; rm -rf "${poetry_keg}"' EXIT
    "${python_opt}/bin/python3.12" -m venv "${poetry_keg}"
    time "${poetry_keg}/bin/python" -m pip install --disable-pip-version-check --only-binary=:all: "poetry==2.5.3"
    ln -s "${poetry_keg}" "${poetry_opt}"
    "${poetry_opt}/bin/poetry" --version

    # This Intel smoke test deliberately skips Homebrew dependency builds.
    time brew install --ignore-dependencies "${1}"
  )
}

test_intel_formula() {
  # brew test refuses to run when ignored dependencies are absent. Run the
  # formula's test body directly; arm64 runs the normal Homebrew test.
  local formula_prefix formula_python
  formula_prefix="$(brew --prefix "${1}")"
  formula_python="${formula_prefix}/libexec/venv/bin/python"
  "${formula_python}" -I -m pip check
  "${formula_python}" -I -c '
from bitcoin_safe.dynamic_lib_load import check_qr_packaging
import bdkpython, hwilib, pysequoia
from PyQt6 import QtCore, QtWidgets, QtCharts
check_qr_packaging()
'
}

test_launcher() (
  local appdir app expected_sha actual_sha sha_output arch
  appdir="${RUNNER_TEMP:?}/BitcoinSafeApps"
  mkdir -p "${appdir}"
  arch="$(uname -m)"
  if [[ "${arch}" == "x86_64" ]]; then
    install_intel_formula "${stable}"
  fi

  # On arm64 the cask also installs the formula and its dependencies.
  time brew install --cask --appdir="${appdir}" "${cask}"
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
  "${app}/Contents/MacOS/bitcoin-safe" --help >"${RUNNER_TEMP}/bitcoin-safe-help.txt"
  grep -q -- '--network' "${RUNNER_TEMP}/bitcoin-safe-help.txt"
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
  if [[ "${arch}" == x86_64 ]]; then
    install_intel_formula "${nightly}"
    test_intel_formula "${nightly}"
    formula_prefix="$(brew --prefix "${nightly}")"
    "${formula_prefix}/bin/bitcoin-safe-main" --help >"${RUNNER_TEMP:?}/bitcoin-safe-main-help.txt"
    grep -q -- '--network' "${RUNNER_TEMP}/bitcoin-safe-main-help.txt"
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
