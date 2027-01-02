class BitcoinSafeMain < Formula
  desc "Development snapshot of Bitcoin Safe from the upstream main branch"
  homepage "https://bitcoin-safe.org/"
  # Snapshot fields managed by scripts/sync_release.py --nightly.
  url "https://github.com/andreasgriffin/bitcoin-safe/archive/b97112933e74bb8fcb6d3985af96a07c0d348433.tar.gz"
  version "2.5.0-dev.0"
  sha256 "2cb65a7736524e87afd22cad212f7806f3d950af05142c8203e1833dca73dd02"
  license "GPL-3.0-only"
  revision 4
  version_scheme 2

  depends_on "gnupg"
  depends_on "libusb"
  depends_on :macos

  # Keep wheel-provided @rpath install names; pysequoia has limited Mach-O header space.
  preserve_rpath

  # Both builds bundle Expat to avoid the macOS 26.0–26.2 system Expat mismatch.
  # https://github.com/Homebrew/homebrew-core/issues/277330
  resource "cpython" do
    on_arm do
      url "https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.12.16%2B20261215-aarch64-apple-darwin-install_only.tar.gz"
      sha256 "8f49cf65aeaf5f9e412ba809c8fd298bdd062e51995dcbe68fc566d70495ead4"
    end
    on_intel do
      url "https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.12.16%2B20261215-x86_64-apple-darwin-install_only.tar.gz"
      sha256 "b97d29d167d50b9e266b853edfcf8a2ff7923fb063cdf72c7e8f62e4ea9fc2f6"
    end
  end

  # Poetry retrieves locked dependencies from PyPI and GitHub at build time.
  allow_network_access! :build

  def install
    # Keep the source tree and the editable root package at a permanent keg path.
    project = libexec/"app"
    project.install Dir.glob("*", File::FNM_DOTMATCH).reject { |p| [".", "..", ".git"].include?(p) }
    ENV.delete("CONDA_PREFIX")
    ENV.delete("PYTHONPATH")
    ENV.delete("PYTHONHOME")
    ENV.delete("VIRTUAL_ENV")
    runtime = libexec/"python"
    runtime.install resource("cpython")
    python = runtime/"bin/python3.12"
    system python, "-I", "-c", <<~PYTHON
      try:
          import pyexpat, ssl
      except ImportError as error:
          raise SystemExit(f"Private Python compatibility check failed: {error}. "
                           "Update macOS and retry, or use the Bitcoin Safe DMG.")
    PYTHON

    # Bootstrap Poetry separately, using only wheels verified against the project lock.
    tools = buildpath/"tools"
    system python, "-I", "-m", "venv", tools
    system tools/"bin/python", "-I", "-c", <<~PYTHON
      import hashlib, pathlib, subprocess, sys, tomllib
      packages = tomllib.loads(pathlib.Path("#{project}/poetry.lock").read_text())["package"]
      pins = [p["name"] + "==" + p["version"] for p in packages if "dev" in p["groups"]]
      if not any(pin.startswith("poetry==") for pin in pins):
          raise SystemExit("Missing Poetry build dependency in poetry.lock")
      pathlib.Path("constraints.txt").write_text(chr(10).join(pins))
      pip = [sys.executable, "-I", "-m", "pip", "--isolated", "--disable-pip-version-check"]
      subprocess.run([*pip, "download", "--only-binary=:all:", "-c", "constraints.txt",
                      "-d", "wheels", "poetry"], check=True)
      hashes = {f["hash"] for p in packages for f in p["files"]}
      for wheel in pathlib.Path("wheels").iterdir():
          if "sha256:" + hashlib.sha256(wheel.read_bytes()).hexdigest() not in hashes:
              raise SystemExit(f"Unverified Poetry dependency: {wheel.name}")
      subprocess.run([*pip, "install", "--no-index", "--find-links=wheels", "poetry"], check=True)
    PYTHON

    venv = libexec/"venv"
    system python, "-I", "-m", "venv", venv
    ENV["VIRTUAL_ENV"] = venv.to_s
    ENV["POETRY_CONFIG_DIR"] = (buildpath/"poetry-config").to_s
    ENV["POETRY_CACHE_DIR"] = (buildpath/"poetry-cache").to_s
    ENV["POETRY_DATA_DIR"] = (buildpath/"poetry-data").to_s
    ENV["POETRY_VIRTUALENVS_CREATE"] = "true"
    ENV["POETRY_INSTALLER_RE_RESOLVE"] = "false"
    ENV["POETRY_NO_INTERACTION"] = "1"
    ENV.prepend_path "PATH", venv/"bin"

    cd project do
      poetry_path = (tools/"bin/poetry").to_s
      system poetry_path, "check", "--lock"
      actual_venv = Utils.safe_popen_read(poetry_path, "env", "info", "--path").strip
      raise "Unexpected Poetry environment: #{actual_venv}" if Pathname(actual_venv).realpath != venv.realpath

      system poetry_path, "install", "--only", "main", "--no-interaction"
    end

    (bin/"bitcoin-safe-main").write <<~SH
      #!/bin/sh
      export PATH="#{venv}/bin:#{HOMEBREW_PREFIX}/bin:$PATH"
      export BITCOIN_SAFE_INSTALL_METHOD=homebrew
      export BITCOIN_SAFE_HOMEBREW_FORMULA=andreasgriffin/bitcoin-safe/bitcoin-safe-main
      exec "#{venv}/bin/python" -I -m bitcoin_safe "$@"
    SH
    chmod 0755, bin/"bitcoin-safe-main"
  end

  def caveats
    <<~EOS
      Start the development version:
        bitcoin-safe-main

      Update it:
        brew update
        brew upgrade andreasgriffin/bitcoin-safe/bitcoin-safe-main

      Nightly builds may be unstable and use the same wallet/configuration data
      as the stable version. Back up your wallets before testing. Do not run
      both versions against the same data at the same time.
    EOS
  end

  test do
    python = libexec/"venv/bin/python"
    system python, "-I", "-m", "pip", "check"
    system python, "-I", "-c", <<~PYTHON
      import pathlib, pyexpat, ssl, subprocess, sys
      assert pathlib.Path(sys.base_prefix).resolve() == pathlib.Path("#{libexec}/python").resolve()
      links = subprocess.check_output(["/usr/bin/otool", "-L", pyexpat.__file__], text=True)
      assert "/usr/lib/libexpat" not in links, links
      from bitcoin_safe.dynamic_lib_load import check_qr_packaging
      import bdkpython, hwilib, pysequoia
      from PyQt6 import QtCore, QtWidgets, QtCharts
      check_qr_packaging()
    PYTHON
    assert_match "--network", shell_output("#{bin}/bitcoin-safe-main --help")
  end
end
