#!/bin/sh
# Builds build/LabMonitor.app from the Swift package (no Xcode project needed) and installs it
# as /Applications/Lab Monitor.app, quitting any running copy first.
#   ./scripts/build-app.sh          # build and install
#   ./scripts/build-app.sh --open   # build, install and launch
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product LabMonitor
BIN="$(swift build -c release --show-bin-path)/LabMonitor"

APP=build/LabMonitor.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/LabMonitor"
# The app streams this to the Pi on every poll.
cp Sources/LabMonitor/Resources/collector.py Sources/LabMonitor/Resources/installer.py Sources/LabMonitor/Resources/recorder.py "$APP/Contents/Resources/"

# App icon: Assets/AppIcon.svg -> every size macOS needs -> AppIcon.icns
swift scripts/render-icon.swift Assets/AppIcon.svg build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Lab Monitor</string>
  <key>CFBundleDisplayName</key><string>Lab Monitor</string>
  <key>CFBundleIdentifier</key><string>dev.example.LabMonitor</string>
  <key>CFBundleExecutable</key><string>LabMonitor</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Ad-hoc signature so macOS will launch it locally (not for distribution).
codesign --force --sign - "$APP"
# Finder/Dock cache icons by path; nudge them to pick up a changed icon.
touch "$APP"
echo "Built $APP"

# Quit a running copy, so the next launch is this build and not the old process.
if pkill -x LabMonitor; then
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x LabMonitor >/dev/null || break; sleep 0.3; done
fi

# Install where Alfred, Spotlight and Launchpad look, replacing the old copy,
# so searching for "Lab Monitor" only ever finds the newest build.
INSTALLED="/Applications/Lab Monitor.app"
rm -rf "$INSTALLED"
ditto "$APP" "$INSTALLED"
touch "$INSTALLED"
echo "Installed $INSTALLED"

if [ "${1:-}" = "--open" ]; then open "$INSTALLED"; fi
