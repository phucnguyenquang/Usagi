#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
src=${1:-.}
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
cp "$src"/Sources/*.swift Resources/*.svg "$t/"
cp Bench/main.swift Bench/holder.swift "$t/"
cd "$t"
sed -i '' 's|    let dirs = .*|    let dirs = [home+"/fixture-only"]|
s|let home = FileManager.default.homeDirectoryForCurrentUser.path|let home = String(cString:realpath(CommandLine.arguments[1],nil)!)|
/^func query(.*{$/a\
    let startSQL=CACurrentMediaTime(); defer { sqlCount+=1; sqlTime+=CACurrentMediaTime()-startSQL }
1i\
import QuartzCore
' Data.swift
sed -i '' '/^func openRollouts().*{$/a\
    let startTool=ProcessInfo.processInfo.systemUptime; defer { tools+=1; toolTime+=ProcessInfo.processInfo.systemUptime-startTool }
' CodexLog.swift
sed -i '' 's/in self?.check() }/in recoveries+=1; self?.check() }/' Watch.swift
grep -q 'let dirs = .*fixture-only' Data.swift
grep -q 'let home = .*CommandLine.arguments' Data.swift
swiftc holder.swift -o codex
rm holder.swift
swiftc -O -whole-module-optimization -target "$(uname -m)-apple-macos26.0" *.swift -o replay
./replay "$t"
