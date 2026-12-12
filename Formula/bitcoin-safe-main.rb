class BitcoinSafeMain < Formula
  desc "Development snapshot of Bitcoin Safe from the upstream main branch"
  homepage "https://bitcoin-safe.org/"
  # Snapshot fields managed by scripts/sync_release.py --nightly.
  url "https://github.com/andreasgriffin/bitcoin-safe/archive/617b67c0ac5994840b22cc95bc7a9a5f5423bf29.tar.gz"
  version "2.5.0a0"
  sha256 "1e89af52c739c765de7a84c1e3cbfc6dadc6902d0775886c21aa269642772876"
  license "GPL-3.0-only"
  version_scheme 1

  depends_on "poetry" => :build
  depends_on "gnupg"
  depends_on "libusb"
  depends_on :macos
  depends_on "python@3.12"

  # Keep wheel-provided @rpath install names; pysequoia has limited Mach-O header space.
  preserve_rpath

  # Poetry retrieves locked dependencies from PyPI and GitHub at build time.
  allow_network_access! :build

  def install
    # Keep the source tree and the editable root package at a permanent keg path.
    project = libexec/"app"
    project.install Dir.glob("*", File::FNM_DOTMATCH).reject { |p| [".", "..", ".git"].include?(p) }
    python = formula_opt_bin("python@3.12")/"python3.12"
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

      poetry_path = (formula_opt_bin("poetry")/"poetry").to_s
      puts "Poetry executable: #{poetry_path}"
      system poetry_path, "--version"
      system poetry_path, "-vvv", "check", "--lock"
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
      from bitcoin_safe.dynamic_lib_load import check_qr_packaging
      import bdkpython, hwilib, pysequoia
      from PyQt6 import QtCore, QtWidgets, QtCharts
      check_qr_packaging()
    PYTHON
    assert_match "--network", shell_output("#{bin}/bitcoin-safe-main --help")
  end
end
