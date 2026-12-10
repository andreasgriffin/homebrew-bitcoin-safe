class BitcoinSafe < Formula
  desc "Desktop software for managing Bitcoin cold storage wallets"
  homepage "https://bitcoin-safe.org/"
  # Release fields managed by scripts/sync_release.py; initial development snapshot.
  url "https://github.com/andreasgriffin/bitcoin-safe/archive/617b67c0ac5994840b22cc95bc7a9a5f5423bf29.tar.gz"
  version "2.5.0a0"
  version_scheme 1
  revision 2
  sha256 "1e89af52c739c765de7a84c1e3cbfc6dadc6902d0775886c21aa269642772876"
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
    assert_match "--network", shell_output("#{bin}/bitcoin-safe --help")
  end
end
