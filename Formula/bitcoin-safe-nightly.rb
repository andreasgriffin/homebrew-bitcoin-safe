class BitcoinSafeNightly < Formula
  desc "Development snapshot of Bitcoin Safe from the upstream main branch"
  homepage "https://bitcoin-safe.org/"
  # Snapshot fields managed by scripts/sync_release.py --nightly.
  url "https://github.com/andreasgriffin/bitcoin-safe/archive/1e7286c62a01e4c561beff35eb0244d5cd5a1ac9.tar.gz"
  version "2.5.0-dev.0"
  revision 2
  sha256 "dbd5d2429be76fe94d32165b4cbd2737044f5a2cea8aa48b66c07aa13ed8d262"
  license "GPL-3.0-only"

  depends_on :macos
  depends_on "poetry" => :build
  depends_on "python@3.12"
  depends_on "libusb"
  depends_on "gnupg"

  # Keep wheel-provided @rpath install names; pysequoia has limited Mach-O header space.
  preserve_rpath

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

    # Delocate gives bundled wheel libraries synthetic /DLC/ IDs, while
    # their actual dependency references use @loader_path. Homebrew otherwise
    # expands these IDs to long opt paths that may exceed the Mach-O header.
    # Keep a short, package-specific ID protected by preserve_rpath.
    Dir.glob("#{venv}/lib/python3.12/site-packages/**/.dylibs/*.dylib", File::FNM_DOTMATCH).sort.each do |dylib|
      next if File.symlink?(dylib)

      ids = Utils.safe_popen_read("/usr/bin/otool", "-D", dylib).lines.map(&:strip).grep(%r{\A/DLC/}).uniq
      next if ids.empty?
      raise "Unexpected delocate IDs in #{dylib}: #{ids.inspect}" unless ids.one?

      old_id = ids.first
      relative_id = old_id.delete_prefix("/DLC/").sub("/.dylibs/", "/")
      new_id = "@rpath/#{relative_id}"
      raise "Cannot shorten delocate ID #{old_id}" unless new_id.bytesize <= old_id.bytesize

      system "/usr/bin/install_name_tool", "-id", new_id, dylib
      # Editing Mach-O load commands invalidates any existing signature.
      system "/usr/bin/codesign", "--force", "--sign", "-", dylib
    end

    (bin/"bitcoin-safe-nightly").write <<~SH
      #!/bin/sh
      export PATH="#{venv}/bin:#{HOMEBREW_PREFIX}/bin:$PATH"
      export BITCOIN_SAFE_INSTALL_METHOD=homebrew
      export BITCOIN_SAFE_HOMEBREW_FORMULA=andreasgriffin/bitcoin-safe/bitcoin-safe-nightly
      exec "#{venv}/bin/python" -I -m bitcoin_safe "$@"
    SH
    chmod 0755, bin/"bitcoin-safe-nightly"
  end

  def caveats
    <<~EOS
      Start the development version:
        bitcoin-safe-nightly

      Update it:
        brew update
        brew upgrade andreasgriffin/bitcoin-safe/bitcoin-safe-nightly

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
      import io
      from PIL import Image, _imagingft
      for fmt in ("PNG", "JPEG"):
          buf = io.BytesIO()
          Image.new("RGB", (2, 2)).save(buf, format=fmt)
          buf.seek(0)
          with Image.open(buf) as image:
              image.load()
              assert image.size == (2, 2)
    PYTHON
    assert_match "--network", shell_output("#{bin}/bitcoin-safe-nightly --help")
  end
end
