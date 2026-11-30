#!/usr/bin/env bash
# Display Control: build, stamp, install and launch the local Debug build.
#
# The Debug build has its own identity ("Display Control Debug", <release id>.debug) so its
# settings, login item, permissions and menu bar slot never collide with an installed release.
# App/Info.plist keeps the release values; only the assembled copy is stamped.
set -euo pipefail
cd "$(dirname "$0")/.."

RELEASE_APP_NAME="Display Control"
RELEASE_BUNDLE_ID="com.dragonapp.display-control"
SOURCE_BIN_NAME="DisplayControl"
DEBUG_APP_NAME="$RELEASE_APP_NAME Debug"
DEBUG_BUNDLE_ID="$RELEASE_BUNDLE_ID.debug"
DEBUG_BIN_NAME="$DEBUG_APP_NAME"
BUNDLE_INPUTS="App"   # CONFORMANCE §R16
SIGNING_IDENTITY="Developer ID Application: Lung Sang Chan (4AF3KGGV29)"
LOGIN_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --build-only ) ]]; then
  echo "Usage: $0 [--build-only]" >&2
  exit 2
fi

swift build -c debug
BIN_DIR="$(swift build -c debug --show-bin-path)"

APP="$BIN_DIR/$DEBUG_APP_NAME.app"
INSTALLED="/Applications/$DEBUG_APP_NAME.app"

# Every rm -rf and kill below acts on the Debug identity only.
if [[ "$DEBUG_APP_NAME" != *" Debug" || "$DEBUG_APP_NAME" == */* \
      || "$DEBUG_BUNDLE_ID" != "$RELEASE_BUNDLE_ID.debug" \
      || "$BIN_DIR" != /* || ! -x "$BIN_DIR/$SOURCE_BIN_NAME" ]]; then
  echo "error: refusing to package or clean a non-Debug identity" >&2
  exit 1
fi
if [[ $# -eq 0 && -e "$INSTALLED" ]]; then
  INSTALLED_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INSTALLED/Contents/Info.plist" 2>/dev/null || true)"
  if [[ "$INSTALLED_ID" != "$DEBUG_BUNDLE_ID" ]]; then
    echo "error: refusing to replace '$INSTALLED' (bundle id '$INSTALLED_ID')" >&2
    exit 1
  fi
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/$SOURCE_BIN_NAME" "$APP/Contents/MacOS/$DEBUG_BIN_NAME"
cp "$BUNDLE_INPUTS/Info.plist" "$APP/Contents/Info.plist"
cp "$BUNDLE_INPUTS/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

PLIST="$APP/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy
stamp() {  # Set, or Add when the key is missing
  "$PB" -c "Set :$1 $2" "$PLIST" 2>/dev/null || "$PB" -c "Add :$1 string $2" "$PLIST"
}
stamp_bool() {
  "$PB" -c "Set :$1 $2" "$PLIST" 2>/dev/null || "$PB" -c "Add :$1 bool $2" "$PLIST"
}

stamp CFBundleName "$DEBUG_APP_NAME"
stamp CFBundleDisplayName "$DEBUG_APP_NAME"
stamp CFBundleIdentifier "$DEBUG_BUNDLE_ID"
stamp CFBundleExecutable "$DEBUG_BIN_NAME"
stamp DragonBuildChannel Debug

mkdir -p "$APP/Contents/Library/LaunchAgents"
cp "$BUNDLE_INPUTS/LaunchAgentsDebug/$DEBUG_BUNDLE_ID.recovery.plist" "$APP/Contents/Library/LaunchAgents/"

# Build number = git commit count; commit date = HEAD's committer date. Together they make
# About's version line identify one commit: "v0.1.0 Debug (n) · <date> UTC".
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
stamp CFBundleVersion "$BUILD"
COMMIT_DATE="$(git log -1 --format=%cI 2>/dev/null || true)"
if [[ -n "$COMMIT_DATE" ]]; then
  "$PB" -c "Set :DragonCommitDate $COMMIT_DATE" "$PLIST" 2>/dev/null \
    || "$PB" -c "Add :DragonCommitDate string $COMMIT_DATE" "$PLIST"
fi

# The version stays the numeric release candidate. "Debug" is the channel label above.
SHORT="$("$PB" -c 'Print :CFBundleShortVersionString' "$PLIST")"
if [[ ! "$SHORT" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: CFBundleShortVersionString must be numeric X.Y.Z, got '$SHORT'" >&2
  exit 1
fi

# The app never starts Sparkle in a Debug build; removing the feed makes that true in the
# plist as well, so the Debug build can never read the production appcast.
"$PB" -c "Delete :SUFeedURL" "$PLIST" 2>/dev/null || true
stamp_bool SUEnableAutomaticChecks false
stamp_bool SUAutomaticallyUpdate false

# SwiftPM resource bundles (the app's and the kit's strings) go in Contents/Resources. Both
# are required; a missing one fails the script before the installed copy is replaced.
for RESOURCE_BUNDLE in DisplayControl_DisplayControl.bundle DragonKit_DragonKit.bundle; do
  if [[ ! -d "$BIN_DIR/$RESOURCE_BUNDLE" ]]; then
    echo "error: $RESOURCE_BUNDLE not found in $BIN_DIR" >&2
    exit 1
  fi
  cp -R "$BIN_DIR/$RESOURCE_BUNDLE" "$APP/Contents/Resources/"
done

# Sparkle.framework, linked by DragonKitUpdates, so the moved app can load it. SwiftPM copies
# it next to the binary.
if [[ ! -d "$BIN_DIR/Sparkle.framework" ]]; then
  echo "error: Sparkle.framework not found in $BIN_DIR" >&2
  exit 1
fi
cp -R "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/"

# Use Developer ID so the designated requirement uses the Debug bundle ID and team across rebuilds.
if ! codesign --force --deep --timestamp=none --keychain "$LOGIN_KEYCHAIN" \
      --sign "$SIGNING_IDENTITY" "$APP" >/dev/null; then
  echo "error: Debug signing requires an accessible '$SIGNING_IDENTITY' identity in the login keychain." >&2
  exit 1
fi
codesign --verify --deep --strict "$APP"

if [[ $# -eq 1 ]]; then
  echo "Built $DEBUG_APP_NAME v$SHORT Debug (build $BUILD)"
  echo "  path: $APP"
  exit 0
fi

# Quit the running Debug copy, selected by its exact bundle id so a release copy is never
# touched, and wait for it to exit before its bundle is replaced.
swift - "$DEBUG_BUNDLE_ID" <<'SWIFT'
import AppKit

let running = NSRunningApplication.runningApplications(withBundleIdentifier: CommandLine.arguments[1])
for app in running { app.terminate() }
let deadline = Date().addingTimeInterval(5)
while running.contains(where: { !$0.isTerminated }) && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
}
guard running.allSatisfy({ $0.isTerminated }) else {
    fputs("error: the previous Debug app did not quit; leaving its bundle in place\n", stderr)
    exit(1)
}
SWIFT

rm -rf "$INSTALLED"
ditto "$APP" "$INSTALLED"
rm -rf "$APP"   # keep one bundle with the Debug id on disk: the installed one
open -n "$INSTALLED"

echo "Launched $DEBUG_APP_NAME v$SHORT Debug (build $BUILD)"
echo "  id:   $DEBUG_BUNDLE_ID"
echo "  path: $INSTALLED"
