#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
name=CaCrFrameIsle
mode="${1:-run}"
app="$PWD/.build/Build/Products/Debug/$name.app"
binary="$app/Contents/MacOS/$name"

case "$mode" in
    run|--debug|--logs|--telemetry|--verify) ;;
    *) echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2; exit 2 ;;
esac

# Only stop a debug instance built from this checkout.
while read -r pid; do
    if [[ "$(ps -p "$pid" -o comm=)" == "$binary" ]]; then
        kill "$pid"
    fi
done < <(pgrep -x "$name" || true)

xcodebuild -quiet -project "$name.xcodeproj" -scheme "$name" \
    -configuration Debug -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$PWD/.build" build

if [[ "$mode" == --debug ]]; then
    exec lldb -- "$binary"
fi

/usr/bin/open -n "$app"
case "$mode" in
    --logs) /usr/bin/log stream --info --style compact --predicate "process == \"$name\"" ;;
    --telemetry) /usr/bin/log stream --info --style compact --predicate 'subsystem == "com.cacr.frameisle"' ;;
    --verify)
        sleep 1
        pgrep -x "$name" | while read -r pid; do ps -p "$pid" -o comm=; done | grep -Fx "$binary"
        ;;
esac
