#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# build.sh  –  Build Sshuttle VPN.app
#
# Usage:
#   chmod +x build.sh
#   ./build.sh
#
# Requirements: macOS 12+, Xcode Command Line Tools
#   Install with:  xcode-select --install
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

APP="Sshuttle VPN"
BUNDLE="${APP}.app"
BIN_NAME="SshuttleVPN"
SRC="SshuttleVPN.swift"

# ── Detect architecture ──────────────────────────────────────────────────────
ARCH=$(uname -m)
if [[ "$ARCH" == "arm64" ]]; then
    TARGET="arm64-apple-macos12.0"
else
    TARGET="x86_64-apple-macos12.0"
fi

echo "🔨  Compiling for $TARGET …"
swiftc \
    -framework Cocoa \
    -framework Foundation \
    -target "$TARGET" \
    -O \
    "$SRC" \
    -o "$BIN_NAME"

echo "🎨  Building app icon …"
if [ -d "AppIcon.iconset" ]; then
    iconutil -c icns AppIcon.iconset -o AppIcon.icns
    echo "    AppIcon.icns created"
else
    echo "    WARNING: AppIcon.iconset not found, skipping icon"
fi

echo "📦  Assembling app bundle …"
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS"
mkdir -p "$BUNDLE/Contents/Resources"

cp "$BIN_NAME"  "$BUNDLE/Contents/MacOS/$BIN_NAME"
cp Info.plist   "$BUNDLE/Contents/"
if [ -f "AppIcon.icns" ]; then
    cp AppIcon.icns "$BUNDLE/Contents/Resources/"
fi

# Remove intermediate binary
rm "$BIN_NAME"

# Make executable
chmod +x "$BUNDLE/Contents/MacOS/$BIN_NAME"

echo ""
echo "✅  Done!  Built: $BUNDLE"
echo ""
echo "To run:   open \"$BUNDLE\""
echo "To install: cp -r \"$BUNDLE\" /Applications/"
echo ""
echo "NOTE: On first launch macOS may say the app can't be opened."
echo "      Fix with:  xattr -cr \"$BUNDLE\""
echo "      Then try opening again."
