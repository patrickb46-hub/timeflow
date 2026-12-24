#!/bin/bash
# 业务层自检：直接驱动 AppState（不开窗口），验证拖拽/右键/结束今日/导出等逻辑
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/TimeFlow/build"
mkdir -p "$BUILD/tmp" "$BUILD/modulecache"
export TMPDIR="$BUILD/tmp"

swiftc \
  -module-cache-path "$BUILD/modulecache" \
  -o "$BUILD/harness" \
  "$ROOT/TimeFlow/Engine/Models.swift" \
  "$ROOT/TimeFlow/Engine/Scheduler.swift" \
  "$ROOT/TimeFlow/Engine/XLSXWriter.swift" \
  "$ROOT/TimeFlow/Core/Store.swift" \
  "$ROOT/TimeFlow/App/SystemBridge.swift" \
  "$ROOT/TimeFlow/App/AppState.swift" \
  "$ROOT/TimeFlow/Tests/Harness/main.swift"

rm -rf "$BUILD/harness-data"
"$BUILD/harness" --data-dir "$BUILD/harness-data"
