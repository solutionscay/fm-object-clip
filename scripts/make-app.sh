#!/bin/zsh
# Builds the release binaries and wraps them in an app bundle with an ad hoc signature: build/FMObjectClip.app
# The command-line tool goes into the bundle (Contents/MacOS/fmclip) and into build/bin/.
# Usage: scripts/make-app.sh   (from any folder). VERSION=1.2 scripts/make-app.sh sets the version in Info.plist.
# Sparkle.framework (the in-app updater) goes into Contents/Frameworks. Info.plist gets the update feed and the
# public EdDSA key: SPARKLE_FEED_URL and SPARKLE_PUBLIC_ED_KEY change them, for example for a test feed.
# To sign with a Developer ID and notarize, run scripts/sign-and-notarize.sh after this script.
set -euo pipefail
cd "${0:A:h}/.."
version=${VERSION:-1.1}
feed=${SPARKLE_FEED_URL:-https://github.com/solutionscay/fm-object-clip/releases/latest/download/appcast.xml}
# The public half of the key pair. The private half is the SPARKLE_ED_PRIVATE_KEY secret of the repository.
public_key=${SPARKLE_PUBLIC_ED_KEY:-02+7afjCfHG9Go06D5dhUGHKe3artSIxNNnrliApe5g=}
[ -f Resources/AppIcon.icns ] || scripts/make-icon.sh
swift build -c release --product FMObjectClip
swift build -c release --product fmclip
bin=$(swift build -c release --show-bin-path)
app=build/FMObjectClip.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$bin/FMObjectClip" "$app/Contents/MacOS/FMObjectClip"
# Sparkle: SwiftPM puts the framework next to the binaries. ditto keeps its symbolic links and its signature.
framework="$bin/Sparkle.framework"
[ -d "$framework" ] || framework=$(find .build/artifacts -type d -path '*macos*' -name Sparkle.framework -prune | head -n 1)
[ -d "$framework" ] || { echo "error: Sparkle.framework is missing from the build." >&2; exit 1; }
ditto "$framework" "$app/Contents/Frameworks/Sparkle.framework"
# SwiftPM links the binary with @rpath/Sparkle.framework, so the binary must look in Contents/Frameworks.
if ! otool -l "$app/Contents/MacOS/FMObjectClip" | grep '@executable_path/../Frameworks' >/dev/null; then
  install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/FMObjectClip"
fi
# SwiftPM writes the deployment target (13.0) as the SDK version. macOS then draws the app in the old style.
# Write the real SDK version, so that macOS 26 and later use Liquid Glass. Then sign the binary again (ad hoc),
# because Apple silicon runs only signed code. The bundle has no Developer ID signature.
sdk=$(xcrun --sdk macosx --show-sdk-version)
vtool -set-build-version macos 13.0 "$sdk" -replace -output "$app/Contents/MacOS/FMObjectClip" "$app/Contents/MacOS/FMObjectClip"
cp THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>FMObjectClip</string>
  <key>CFBundleIdentifier</key><string>com.solutionscay.fm-object-clip</string>
  <key>CFBundleName</key><string>FMObjectClip</string>
  <key>CFBundleDisplayName</key><string>fm-object-clip</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>SUFeedURL</key><string>$feed</string>
  <key>SUPublicEDKey</key><string>$public_key</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.solutionscay.fm-object-clip.folder</string>
      <key>UTTypeDescription</key><string>fm-object-clip folder</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist" >/dev/null
# The command-line tool: in the bundle and in build/bin/.
cp "$bin/fmclip" "$app/Contents/MacOS/fmclip"
ln -s fmclip "$app/Contents/MacOS/fm-object-clip-cli"
codesign --force --sign - "$app/Contents/MacOS/fmclip"
codesign --force --sign - "$app"
mkdir -p build/bin
cp "$bin/fmclip" build/bin/fmclip
ln -sf fmclip build/bin/fm-object-clip-cli
echo "app: ${PWD}/$app"
echo "cli: ${PWD}/build/bin/fmclip"
echo "cli: ${PWD}/$app/Contents/MacOS/fmclip"
