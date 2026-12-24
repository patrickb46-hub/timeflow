#!/bin/bash
# 命令行自检：建数据、自定义作息、生成计划、落盘、重新读取、导出 Excel
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/TimeFlow/build"
mkdir -p "$BUILD/tmp" "$BUILD/modulecache"
export TMPDIR="$BUILD/tmp"

swiftc \
  -module-cache-path "$BUILD/modulecache" \
  -o "$BUILD/selftest" \
  "$ROOT/TimeFlow/Engine/Models.swift" \
  "$ROOT/TimeFlow/Engine/Scheduler.swift" \
  "$ROOT/TimeFlow/Engine/XLSXWriter.swift" \
  "$ROOT/TimeFlow/Core/Store.swift" \
  "$ROOT/TimeFlow/Tests/Selftest/main.swift"

rm -rf "$BUILD/selftest-data"
"$BUILD/selftest" "$BUILD/selftest-data"
