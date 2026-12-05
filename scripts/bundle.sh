#!/bin/zsh
# Builds a release OpenMacCleaner.app into ./build and enforces the size budget.
#   scripts/bundle.sh            → build/OpenMacCleaner.app
#   scripts/bundle.sh --install  → also copies it to ~/Applications
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Open Mac Cleaner"
BUNDLE_ID="dev.openmaccleaner.app"
VERSION="1.0.0"
BUDGET_KB=10240   # 10 MB: a cleanup app must not be junk itself

ARCH="$(uname -m)"   # arm64 on Apple Silicon, x86_64 on Intel
echo "→ Building release ($ARCH, size-optimised)…"
swift build -c release --arch "$ARCH" --product OpenMacCleaner 2>&1 | grep -E "error|warning: |Compiling|Build complete" || true
BIN="$(swift build -c release --arch "$ARCH" --show-bin-path)/OpenMacCleaner"
[[ -x "$BIN" ]] || { echo "build failed"; exit 1; }

APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/OpenMacCleaner"
strip -x "$APP/Contents/MacOS/OpenMacCleaner"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>OpenMacCleaner</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><true/>
  <key>NSHumanReadableCopyright</key><string>Open source. Cleans safely or not at all.</string>
</dict>
</plist>
PLIST

# Ad-hoc signature: enough to run locally. (Distribution would need a Developer ID + notarisation.)
codesign --force --sign - "$APP" >/dev/null

SIZE_KB=$(du -sk "$APP" | cut -f1)
echo "→ $APP: $(du -sh "$APP" | cut -f1) (binary $(du -h "$APP/Contents/MacOS/OpenMacCleaner" | cut -f1))"
if (( SIZE_KB > BUDGET_KB )); then
  echo "✗ App is ${SIZE_KB} KB, over the ${BUDGET_KB} KB budget." >&2
  exit 1
fi
echo "✓ Within the 10 MB budget."

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p ~/Applications
  rm -rf ~/Applications/"$APP_NAME.app"
  cp -R "$APP" ~/Applications/
  echo "→ Installed to ~/Applications/$APP_NAME.app"
fi
