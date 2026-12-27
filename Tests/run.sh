#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
cp Resources/*.svg "$tmp/"
sed -e 's|    let dirs = .*|    let dirs = [home+"/.local/bin"]|' -e 's|let home = FileManager.default.homeDirectoryForCurrentUser.path|let home = canonical(CommandLine.arguments[1])|' Sources/Data.swift > "$tmp/Data.swift"
grep -Fxq '    let dirs = [home+"/.local/bin"]' "$tmp/Data.swift"
grep -Fxq 'let home = canonical(CommandLine.arguments[1])' "$tmp/Data.swift"
swiftc Bench/holder.swift -o "$tmp/codex"
mkdir -p "$tmp/.local/bin"
cat > "$tmp/success" <<'SH'
#!/bin/sh
printf '%s\n' '{"status":"SUCCESS","response":"Gemini Models\tFive Hour Limit Remaining\t92%\t"}'
SH
cat > "$tmp/.local/bin/codex" <<'SH'
#!/bin/sh
read -r init
echo '{"id":0,"result":{}}'
read -r ready
read -r request
echo '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":12,"windowDurationMins":10080}}}}'
SH
chmod +x "$tmp/success" "$tmp/.local/bin/codex"
swiftc Sources/{App,Desktop,Indicator,Interface,CodexLog,Watch,Features,Forecast,LoginItem,Tandem}.swift "$tmp/Data.swift" Tests/main.swift -o "$tmp/tests"
HOME="$tmp" CODEX_HOME="$tmp/.codex" "$tmp/tests" "$tmp"
