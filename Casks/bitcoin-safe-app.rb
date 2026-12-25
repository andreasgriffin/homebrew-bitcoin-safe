cask "bitcoin-safe-app" do
  # This version describes the launcher, not the Bitcoin-Safe application.
  # Only change it when the launcher or icon itself changes.
  version "1.0.0"
  sha256 "a466182f4470727d44c9ac87be1becc168f666f17970ead8622e4759eec4a89c"

  # Download only the existing macOS icon, from a fixed upstream commit.
  url "https://raw.githubusercontent.com/andreasgriffin/bitcoin-safe/1e7286c62a01e4c561beff35eb0244d5cd5a1ac9/tools/resources/icon.icns"
  name "Bitcoin-Safe (Homebrew)"
  desc "Finder launcher for the Homebrew installation of Bitcoin-Safe"
  homepage "https://bitcoin-safe.org/"

  depends_on formula: "andreasgriffin/bitcoin-safe/bitcoin-safe"
  depends_on :macos
  container type: :naked

  # A distinct name avoids colliding with the standalone DMG installation.
  app "Bitcoin Safe (Homebrew).app"

  # Build only the launcher in Homebrew's staging directory. The app stanza
  # handles installation into appdir and normal removal on uninstall.
  preflight_steps do
    mkdir_p "Bitcoin Safe (Homebrew).app/Contents/MacOS"
    mkdir_p "Bitcoin Safe (Homebrew).app/Contents/Resources"
    copy "icon.icns", "Bitcoin Safe (Homebrew).app/Contents/Resources/icon.icns"
    write_file "Bitcoin Safe (Homebrew).app/Contents/Info.plist", <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>CFBundleName</key><string>Bitcoin Safe (Homebrew)</string>
        <key>CFBundleDisplayName</key><string>Bitcoin Safe (Homebrew)</string>
        <key>CFBundleIdentifier</key><string>org.bitcoin-safe.BitcoinSafe.homebrew</string>
        <key>CFBundleExecutable</key><string>bitcoin-safe</string>
        <key>CFBundleIconFile</key><string>icon.icns</string>
        <key>CFBundlePackageType</key><string>APPL</string>
        <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
        <key>CFBundleShortVersionString</key><string>{{version}}</string>
        <key>CFBundleVersion</key><string>{{version}}</string>
        <key>NSHighResolutionCapable</key><true/>
        <key>NSCameraUsageDescription</key><string>Bitcoin-Safe uses the camera to scan QR codes.</string>
        <key>NSBluetoothAlwaysUsageDescription</key><string>Bitcoin-Safe uses Bluetooth to communicate with supported hardware signers.</string>
      </dict>
      </plist>
    XML
    write_file "Bitcoin Safe (Homebrew).app/Contents/MacOS/bitcoin-safe", <<~SH
      #!/bin/sh
      launcher="{{HOMEBREW_PREFIX}}/opt/bitcoin-safe/bin/bitcoin-safe"
      if [ ! -x "$launcher" ]; then
        /usr/bin/osascript -e 'display alert "Bitcoin-Safe is not installed" message "Reinstall the Bitcoin-Safe Homebrew formula, then open this launcher again."' >&2
        exit 1
      fi
      exec "$launcher" "$@"
    SH
    set_permissions "Bitcoin Safe (Homebrew).app/Contents/MacOS/bitcoin-safe", "0755"
    run "/usr/bin/plutil", args: ["-lint", "{{staged_path}}/Bitcoin Safe (Homebrew).app/Contents/Info.plist"]
  end

  # Homebrew records caveats before installing dependencies. Wait for the app.
  postflight_steps do
    instructions = <<~EOS
      Start Bitcoin Safe (Homebrew)
        Finder: Open "{{appdir}}/Bitcoin Safe (Homebrew).app"
        Terminal: bitcoin-safe

      Update Bitcoin Safe (Homebrew)
        brew update
        brew upgrade andreasgriffin/bitcoin-safe/bitcoin-safe
    EOS
    run "/usr/bin/printf", args: ["%s", instructions], print_stdout: true
  end
end
