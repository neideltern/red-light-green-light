#!/bin/sh
# Builds the app. The build number is the time of the last change of the source files.
#
# Why: macOS (chronod) caches the widget list of the extension. It reads the list again only
# when CFBundleVersion changes. With a constant number, new widgets do not show in the gallery,
# and the descriptions stay from the old build. The number goes to xcodebuild as CURRENT_PROJECT_VERSION.
# Xcode puts it into the Info.plist of the app and the widget before signing.
#
#   scripts/build.sh            build into build/
#   scripts/build.sh --install  build, copy to /Applications and restart
set -eu
cd "$(dirname "$0")/.."
# Private values (team ID, bundle ID prefix) come from .env. XcodeGen puts them into project.yml.
if [ ! -f .env ]; then
  echo "Missing .env: copy .env.example to .env and set your values." >&2
  exit 1
fi
set -a; . ./.env; set +a
N=$(find App Widget Packages/OutageKit/Sources project.yml .env -type f -exec stat -f %m {} + | sort -n | tail -1)
xcodegen generate --quiet
xcodebuild -project OutageWidgets.xcodeproj -scheme OutageWidgets -configuration Debug \
  -derivedDataPath build -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$N" build -quiet
NAME="Red Light, Green Light"
APP="build/Build/Products/Debug/$NAME.app"
DEST="/Applications/$NAME.app"
codesign --verify --deep --strict "$APP"
echo "Built $APP, CFBundleVersion $N"

if [ "${1:-}" = "--install" ]; then
  pkill -x OutageWidgetExtension 2>/dev/null || true
  pkill -x OutageWidgets 2>/dev/null || true
  sleep 1
  LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  # Versions before 0.2.0 had the file name OutageWidgets.app. Remove it: the bundle ID is the same.
  if [ -d /Applications/OutageWidgets.app ]; then
    "$LSR" -u /Applications/OutageWidgets.app 2>/dev/null || true
    rm -rf /Applications/OutageWidgets.app
    echo "Removed the old /Applications/OutageWidgets.app"
  fi
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  "$LSR" -u "$PWD/$APP" 2>/dev/null || true
  "$LSR" -f -R "$DEST"
  # chronod keeps the old version from LaunchServices and rejects the timeline of the new version
  # ("Bundle version did not match"): the widget shows a skeleton. A chronod restart fixes this.
  killall chronod 2>/dev/null || true
  open "$DEST"
  echo "Installed to $DEST"
fi
