#!/usr/bin/env bash
# Builds SpellFix.app (sandboxed, NO network entitlement) and optionally installs it.
#   ./build.sh            build ./dist/SpellFix.app
#   ./build.sh install    also copy it to ~/Applications and link the CLI to ~/.local/bin/spellfix
set -euo pipefail
cd "$(dirname "$0")"

APP=dist/SpellFix.app
swift build -c release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/SpellFix "$APP/Contents/MacOS/SpellFix"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>SpellFix</string>
  <key>CFBundleDisplayName</key><string>SpellFix</string>
  <key>CFBundleIdentifier</key><string>local.spellfix</string>
  <key>CFBundleExecutable</key><string>SpellFix</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# App Sandbox with no com.apple.security.network.client entitlement:
# the kernel blocks every outgoing connection from this process.
codesign --force --sign - --entitlements SpellFix.entitlements --options runtime "$APP"
codesign --verify --verbose=1 "$APP"
echo "Built $APP"

if [[ "${1:-}" == "install" ]]; then
  mkdir -p "$HOME/Applications" "$HOME/.local/bin"
  rm -rf "$HOME/Applications/SpellFix.app"
  cp -R "$APP" "$HOME/Applications/"
  ln -sf "$HOME/Applications/SpellFix.app/Contents/MacOS/SpellFix" "$HOME/.local/bin/spellfix"
  echo "Installed ~/Applications/SpellFix.app and ~/.local/bin/spellfix"
fi
