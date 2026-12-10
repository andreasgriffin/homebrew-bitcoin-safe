class BitcoinSafe < Formula
  desc "Desktop software for managing Bitcoin cold storage wallets"
  homepage "https://bitcoin-safe.org/"
  # Release fields managed by scripts/sync_release.py; initial development snapshot.
  url "https://github.com/andreasgriffin/bitcoin-safe/archive/1e7286c62a01e4c561beff35eb0244d5cd5a1ac9.tar.gz"
  version "2.5.0-dev.20261209"
  revision 1
  sha256 "dbd5d2429be76fe94d32165b4cbd2737044f5a2cea8aa48b66c07aa13ed8d262"
  license "GPL-3.0-only"

  depends_on :macos
  depends_on "poetry" => :build
  depends_on "python@3.12"
  depends_on "libusb"
  depends_on "gnupg"

  # Poetry retrieves locked dependencies from PyPI and GitHub at build time.
  allow_network_access! :build

  def install
    # Keep the source tree and the editable root package at a permanent keg path.
    project = libexec/"app"
    project.install Dir.glob("*", File::FNM_DOTMATCH).reject { |p| [".", "..", ".git"].include?(p) }
    python = Formula["python@3.12"].opt_bin/"python3.12"
    venv = libexec/"venv"
    system python, "-m", "venv", venv

    # Isolate Poetry's state; do not modify the user's Poetry or Python settings.
    ENV["VIRTUAL_ENV"] = venv.to_s
    ENV.delete("CONDA_PREFIX")
    ENV.delete("PYTHONPATH")
    ENV.delete("PYTHONHOME")
    ENV["POETRY_CONFIG_DIR"] = (buildpath/"poetry-config").to_s
    ENV["POETRY_CACHE_DIR"] = (buildpath/"poetry-cache").to_s
    ENV["POETRY_DATA_DIR"] = (buildpath/"poetry-data").to_s
    ENV["POETRY_VIRTUALENVS_CREATE"] = "true"
    ENV["POETRY_INSTALLER_RE_RESOLVE"] = "false"
    ENV["POETRY_NO_INTERACTION"] = "1"
    ENV.prepend_path "PATH", venv/"bin"

    cd project do
      raise "Missing poetry.lock" unless (project/"poetry.lock").file?

      system "poetry", "check", "--lock"
      actual_venv = Utils.safe_popen_read("poetry", "env", "info", "--path").strip
      raise "Unexpected Poetry environment: #{actual_venv}" unless Pathname(actual_venv).realpath == venv.realpath

      system "poetry", "install", "--only", "main", "--no-interaction"
    end

    (bin/"bitcoin-safe").write <<~SH
      #!/bin/sh
      export PATH="#{venv}/bin:#{HOMEBREW_PREFIX}/bin:$PATH"
      export BITCOIN_SAFE_INSTALL_METHOD=homebrew
      exec "#{venv}/bin/python" -I -m bitcoin_safe "$@"
    SH
    chmod 0755, bin/"bitcoin-safe"
  end

  test do
    python = libexec/"venv/bin/python"
    system python, "-I", "-m", "pip", "check"
    system python, "-I", "-c", <<~PYTHON
      from bitcoin_safe.dynamic_lib_load import check_qr_packaging
      import bdkpython, hwilib, pysequoia
      from PyQt6 import QtCore, QtWidgets, QtCharts
      check_qr_packaging()
    PYTHON
    assert_match "--network", shell_output("#{bin}/bitcoin-safe --help")
  end
end
