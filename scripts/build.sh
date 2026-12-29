#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="/Applications/AgyDock.app"
LEGACY_APP_PATH="/Applications/AgyTodo.app"
BUNDLE_ID="com.agydock.app"

LAUNCH=0
if [[ "${1:-}" == "--launch" ]]; then
  LAUNCH=1
fi

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

ICONSET_DIR="$TMP_DIR/AppIcon.iconset"
swift "$ROOT_DIR/scripts/gen_icon.swift" "$ICONSET_DIR"

TMP_BIN="$TMP_DIR/AgyDock"
swiftc -O -swift-version 5 \
  "$ROOT_DIR/src/Models.swift" \
  "$ROOT_DIR/src/BrandIcon.swift" \
  "$ROOT_DIR/src/SyncManager.swift" \
  "$ROOT_DIR/src/TodoStore.swift" \
  "$ROOT_DIR/src/TokenStore.swift" \
  "$ROOT_DIR/src/DockAppController.swift" \
  "$ROOT_DIR/src/TokenSharedComponents.swift" \
  "$ROOT_DIR/src/TokenStatsView.swift" \
  "$ROOT_DIR/src/TokenOverviewView.swift" \
  "$ROOT_DIR/src/TokenAnalysisView.swift" \
  "$ROOT_DIR/src/TokenViews.swift" \
  "$ROOT_DIR/src/HoverControlPanelView.swift" \
  "$ROOT_DIR/src/StatusBarController.swift" \
  "$ROOT_DIR/src/Views.swift" \
  "$ROOT_DIR/src/AppMain.swift" \
  -framework SwiftUI -framework AppKit -framework Foundation -framework CFNetwork -framework ServiceManagement \
  -o "$TMP_BIN"

killall AgyTodo 2>/dev/null || true
killall AgyDock 2>/dev/null || true

if [[ -d "$LEGACY_APP_PATH" ]]; then
  rm -rf "$LEGACY_APP_PATH"
fi

mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp "$ROOT_DIR/resources/Info.plist" "$APP_PATH/Contents/Info.plist"
iconutil -c icns "$ICONSET_DIR" -o "$APP_PATH/Contents/Resources/AppIcon.icns"
cp "$TMP_BIN" "$APP_PATH/Contents/MacOS/AgyDock"
chmod +x "$APP_PATH/Contents/MacOS/AgyDock"

codesign --force --sign - --identifier "$BUNDLE_ID" "$APP_PATH"
chmod +x "$ROOT_DIR/bin/agy-todo"

echo "Built and installed: $APP_PATH"
if [[ "$LAUNCH" -eq 1 ]]; then
  open -a "$APP_PATH"
fi
