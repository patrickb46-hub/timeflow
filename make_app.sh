#!/bin/bash
# 一键打包 TimeFlow.app（只依赖 Command Line Tools）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/TimeFlow/build"
APP="$BUILD/TimeFlow.app"
SDK="$(xcrun --show-sdk-path)"

echo "== 清理 =="
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$BUILD/tmp" "$BUILD/modulecache"
export TMPDIR="$BUILD/tmp"

SOURCES=(
  "$ROOT/TimeFlow/Engine/Models.swift"
  "$ROOT/TimeFlow/Engine/Scheduler.swift"
  "$ROOT/TimeFlow/Engine/XLSXWriter.swift"
  "$ROOT/TimeFlow/Core/Store.swift"
  "$ROOT/TimeFlow/App/SystemBridge.swift"
  "$ROOT/TimeFlow/App/Pomodoro.swift"
  "$ROOT/TimeFlow/App/WindowKeeper.swift"
  "$ROOT/TimeFlow/App/AppState.swift"
  "$ROOT/TimeFlow/App/Views/Theme.swift"
  "$ROOT/TimeFlow/App/Views/Inputs.swift"
  "$ROOT/TimeFlow/App/Views/TodayView.swift"
  "$ROOT/TimeFlow/App/Views/PomodoroView.swift"
  "$ROOT/TimeFlow/App/Views/TimelineView.swift"
  "$ROOT/TimeFlow/App/Views/SettingsSheet.swift"
  "$ROOT/TimeFlow/App/RootView.swift"
  "$ROOT/TimeFlow/App/AppMain.swift"
)

echo "== 编译 =="
swiftc \
  -sdk "$SDK" \
  -parse-as-library \
  -O \
  -target x86_64-apple-macos15.0 \
  -module-cache-path "$BUILD/modulecache" \
  -o "$APP/Contents/MacOS/TimeFlow" \
  "${SOURCES[@]}"

echo "== 图标 =="
ICON_DIR="$BUILD/icon"
mkdir -p "$ICON_DIR" "$APP/Contents/Resources"
swiftc -sdk "$SDK" -module-cache-path "$BUILD/modulecache" \
  -o "$BUILD/makeicon" "$ROOT/TimeFlow/tools/make_icon.swift"
"$BUILD/makeicon" "$ICON_DIR/icon_1024.png"
rm -rf "$ICON_DIR/AppIcon.iconset"
mkdir -p "$ICON_DIR/AppIcon.iconset"
for s in 16 32 64 128 256 512 1024; do
  sips -z $s $s "$ICON_DIR/icon_1024.png" --out "$ICON_DIR/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null 2>&1
done
cp "$ICON_DIR/AppIcon.iconset/icon_32x32.png"   "$ICON_DIR/AppIcon.iconset/icon_16x16@2x.png"
cp "$ICON_DIR/AppIcon.iconset/icon_64x64.png"   "$ICON_DIR/AppIcon.iconset/icon_32x32@2x.png"
cp "$ICON_DIR/AppIcon.iconset/icon_256x256.png" "$ICON_DIR/AppIcon.iconset/icon_128x128@2x.png"
cp "$ICON_DIR/AppIcon.iconset/icon_512x512.png" "$ICON_DIR/AppIcon.iconset/icon_256x256@2x.png"
cp "$ICON_DIR/AppIcon.iconset/icon_1024x1024.png" "$ICON_DIR/AppIcon.iconset/icon_512x512@2x.png"
iconutil -c icns "$ICON_DIR/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

echo "== Info.plist =="
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>local.timeflow.v1</string>
    <key>CFBundleExecutable</key>
    <string>TimeFlow</string>
    <key>CFBundleName</key>
    <string>TimeFlow</string>
    <key>CFBundleDisplayName</key>
    <string>TimeFlow</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.6</string>
    <key>CFBundleVersion</key>
    <string>8</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>TimeFlow 需要读取你的日历，才能知道你几点上课、哪些时间已经被占用，从而把今天的任务排进空档。</string>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>TimeFlow 需要读取你的提醒事项，把没做完的待办带进今日清单。只读，不回写。</string>
</dict>
</plist>
PLIST

plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "== 签名 =="
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/)/{print $2; exit}')}"
if [ -n "${SIGN_ID:-}" ] && security find-identity -v -p codesigning 2>/dev/null | grep -qF "\"$SIGN_ID\""; then
  echo "使用证书：$SIGN_ID"
  codesign --force --sign "$SIGN_ID" "$APP"
else
  echo "!! 没有代码签名证书，退回 ad-hoc（本地通知会被拒绝）"
  codesign --force --sign - "$APP"
fi
codesign -dv "$APP" 2>&1 | grep -E "Identifier|Authority" || true

echo
echo "打包完成：$APP"
