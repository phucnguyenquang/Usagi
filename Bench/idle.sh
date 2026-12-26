#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
t=$(mktemp -d)
trap 'rm -r "$t"' EXIT
cp -R Sources Resources Info.plist build.sh "$t/"
cp Bench/idle.swift "$t/"
cd "$t"
mkdir -p .codex/sessions
sed -i '' 's|let home = FileManager.default.homeDirectoryForCurrentUser.path|let home = canonical(CommandLine.arguments[1])|
/^func fetch(/,/^}$/c\
func fetch(_ provider:Provider)->[Limit] { [Limit(group:"",window:"Weekly",remaining:82,reset:nil)] }
' Sources/Data.swift
grep -q 'home = canonical(CommandLine' Sources/Data.swift
! grep -q 'app-server' Sources/Data.swift || exit 1
sed -i '' 's/local.phuc.Usagi/local.phuc.UsagiIdleProbe/' Info.plist
bash build.sh
swiftc -O idle.swift -o sample
./sample "$t"
