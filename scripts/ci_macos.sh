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

test_launcher() {
  local appdir app expected_sha actual_sha sha_output arch brew_prefix
  appdir="${RUNNER_TEMP:?}/BitcoinSafeApps"
  mkdir -p "${appdir}"
  arch="$(uname -m)"
  brew_prefix="$(brew --prefix)"
  if [[ "${arch}" == "x86_64" ]]; then
    # Homebrew no longer publishes bottles for Intel macOS. Avoid compiling
    # its large dependency tree just to obtain the build-time Poetry CLI.
    # Install Poetry into a temporary Homebrew-style keg using runner Python
    # 3.12, which is also the Python version required by the application.
    local python_framework python_opt poetry_version poetry_keg poetry_keg_parent poetry_opt
    python_framework="/Library/Frameworks/Python.framework/Versions/3.12"
    python_opt="${brew_prefix}/opt/python@3.12"
    if [[ ! -x "${python_framework}/bin/python3.12" ]]; then
      echo "Runner-provided Python 3.12 is missing: ${python_framework}" >&2
      return 1
    fi
    if [[ ! -x "${python_opt}/bin/python3.12" ]]; then
      rm -rf "${python_opt}"
      ln -s "${python_framework}" "${python_opt}"
    fi

    # Read the current official Poetry formula version, but install it from
    # binary wheels rather than building Homebrew's Intel dependency tree.
    poetry_version="$(
      curl --fail --silent --show-error https://formulae.brew.sh/api/formula/poetry.json |
        ruby -rjson -e 'puts JSON.parse(STDIN.read).fetch("versions").fetch("stable")'
    )"

    # Put the temporary Poetry environment inside a Homebrew-style keg.
    # This keeps its executable and packages inside the prefix visible to
    # Homebrew's build sandbox; a symlink to RUNNER_TEMP is not sufficient.
    poetry_keg_parent="${brew_prefix}/Cellar/poetry-ci"
    poetry_keg="${poetry_keg_parent}/${poetry_version}"
    poetry_opt="${brew_prefix}/opt/poetry"
    if [[ -e "${poetry_opt}" || -L "${poetry_opt}" || -e "${poetry_keg}" ]]; then
      echo "Refusing to overwrite an existing temporary Poetry installation." >&2
      return 1
    fi

    (
      # Clean up the temporary Homebrew-style dependency on success or failure.
      trap 'rm -f "${poetry_opt}"; rm -rf "${poetry_keg}" "${poetry_keg_parent}"' EXIT

      mkdir -p "${poetry_keg_parent}"
      "${python_opt}/bin/python3.12" -m venv "${poetry_keg}"
      "${poetry_keg}/bin/python" -m pip install \\
        --disable-pip-version-check --only-binary=:all: "poetry==${poetry_version}"

      # Wrap Poetry so the formula's `poetry check --lock` runs with maximum
      # verbosity. Homebrew's command log currently records only the argv,
      # hiding the actual validation error that caused the previous failure.
      mv "${poetry_keg}/bin/poetry" "${poetry_keg}/bin/poetry.real"
      cat >"${poetry_keg}/bin/poetry" <<'POETRY_WRAPPER'
#!/usr/bin/env bash
set -euo pipefail
poetry_real="$(dirname "$0")/poetry.real"
if [[ "${1:-}" == "check" && "${2:-}" == "--lock" ]]; then
  echo "Running Poetry lock validation with verbose diagnostics:" >&2
  exec "${poetry_real}" -vvv "$@"
fi
exec "${poetry_real}" "$@"
POETRY_WRAPPER
      chmod 0755 "${poetry_keg}/bin/poetry"

      ln -s "${poetry_keg}" "${poetry_opt}"
      test -x "${poetry_opt}/bin/poetry"
      "${poetry_opt}/bin/poetry" --version

      # The formula declares Poetry as a build dependency. The temporary opt
      # prefix above provides that dependency to superenv without installing
      # Homebrew's full Intel dependency tree or changing the formula.
      brew install --ignore-dependencies "${stable}"
    )
  fi

  # On arm64, the cask installs the formula normally. On Intel it is already
  # installed above, so this only installs the launcher cask.
  brew install --cask --appdir="${appdir}" "${cask}"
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
    # brew test refuses to run when ignored dependencies are absent. Run the
    # formula's test body directly; arm64 runs the normal Homebrew test.
    local formula_prefix formula_python
    formula_prefix="$(brew --prefix "${stable}")"
    formula_python="${formula_prefix}/libexec/venv/bin/python"
    "${formula_python}" -I -m pip check
    "${formula_python}" -I -c '
from bitcoin_safe.dynamic_lib_load import check_qr_packaging
import bdkpython, hwilib, pysequoia
from PyQt6 import QtCore, QtWidgets, QtCharts
check_qr_packaging()
'
  else
    brew test "${stable}"
  fi
  test_gui_startup "${app}"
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
