#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
swiftc Sources/{CodexLog,Watch,Data}.swift Tests/main.swift -o "$tmp/tests"
"$tmp/tests" "$tmp"
