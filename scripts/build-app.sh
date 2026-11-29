#!/bin/bash
# Builds the release product and assembles an ad-hoc-signed "Productivity Timer.app".
# Extra arguments are forwarded to `swift build`.
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="Productivity Timer"
PRODUCT="ProductivityTimer"
FINAL="build/$APP_NAME.app"
STAGING="build/.staging-$$"

# Always clean up the staging dir, even on failure.
trap 'rm -rf "$STAGING"' EXIT

swift build -c release --product "$PRODUCT" "$@"
BIN_DIR="$(swift build -c release --show-bin-path "$@")"

# Assemble the bundle fresh in a staging dir.
rm -rf "$STAGING"
mkdir -p "$STAGING/$APP_NAME.app/Contents/MacOS"
cp "$BIN_DIR/$PRODUCT" "$STAGING/$APP_NAME.app/Contents/MacOS/$PRODUCT"

cat > "$STAGING/$APP_NAME.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Productivity Timer</string>
    <key>CFBundleDisplayName</key>
    <string>Productivity Timer</string>
    <key>CFBundleExecutable</key>
    <string>ProductivityTimer</string>
    <key>CFBundleIdentifier</key>
    <string>local.productivity-timer</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
</dict>
</plist>
PLIST

# Ad-hoc sign before moving into place.
codesign --force --sign - --timestamp=none "$STAGING/$APP_NAME.app"

# Replace the old bundle only after everything above succeeded.
rm -rf "$FINAL"
mv "$STAGING/$APP_NAME.app" "$FINAL"

echo "Built: $PWD/$FINAL"
