#!/bin/bash
# 编译并运行模型/排程/存储/Excel 测试（只依赖 Command Line Tools）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/TimeFlow/build"
mkdir -p "$BUILD/tmp" "$BUILD/modulecache"
export TMPDIR="$BUILD/tmp"

swiftc \
  -module-cache-path "$BUILD/modulecache" \
  -o "$BUILD/engine-tests" \
  "$ROOT/TimeFlow/Engine/Models.swift" \
  "$ROOT/TimeFlow/Engine/Scheduler.swift" \
  "$ROOT/TimeFlow/Engine/XLSXWriter.swift" \
  "$ROOT/TimeFlow/Core/Store.swift" \
  "$ROOT/TimeFlow/Tests/main.swift"

rm -rf "$BUILD/test-data"
"$BUILD/engine-tests" "$BUILD/test-data"
