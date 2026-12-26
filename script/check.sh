#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

name=CaCrFrameIsle
mode=${1:-test}
reports="$PWD/.build/reports"
mkdir -p "$reports"
options=(-project "$name.xcodeproj" -scheme "$name" -derivedDataPath "$PWD/.build")

# Keep the test runner inside the application. UI automation can switch the user's input source.
if grep -En 'bundle\.ui-testing|\.xctest/(XCUI|UITest)' project.yml "$name.xcodeproj/project.pbxproj" ||
   grep -rEn --include='*.swift' 'XCUI(Application|Element|Device|Automation)|\.type(Key|Text)\(|CGEvent|AXIsProcessTrusted|addGlobalMonitorForEvents|requestAccess\(|CGRequestScreenCaptureAccess' "${name}Tests"; then
    echo 'Tests must use in-process views and fixtures without system input or consent requests.' >&2
    exit 1
fi

check_project() {
    local copy
    copy=$(mktemp -d "$PWD/.build/project.XXXXXXXX")
    trap 'rm -rf -- "$copy"' EXIT
    ./script/version.sh >/dev/null
    cp -R project.yml Config "$name" "${name}Tests" Fixtures "$copy/"
    (cd "$copy" && xcodegen generate --quiet)
    for file in project.pbxproj "xcshareddata/xcschemes/$name.xcscheme"; do
        diff -u "$name.xcodeproj/$file" "$copy/$name.xcodeproj/$file" || {
            echo 'Xcode project differs from project.yml. Run make generate.' >&2
            exit 1
        }
    done
    rm -rf -- "$copy"
    trap - EXIT
}

run_build() {
    if ! xcodebuild "${options[@]}" "$@" >"$reports/$mode.log" 2>&1; then
        tail -n 100 "$reports/$mode.log" >&2
        return 1
    fi
}

check_release() {
    run_build -configuration Release -destination 'generic/platform=macOS' build
    local app="$PWD/.build/Build/Products/Release/$name.app"
    codesign --verify --strict --verbose "$app"
    local architectures
    architectures=$(lipo -archs "$app/Contents/MacOS/$name")
    for arch in arm64 x86_64; do
        grep -qw "$arch" <<<"$architectures" || { echo "Missing $arch in $architectures" >&2; return 1; }
    done
    test -s "$app/Contents/Resources/AppIcon.icns"
    local expected actual
    expected=$(./script/version.sh)
    actual=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
    [[ "$actual" == "$expected" ]] || { echo "Expected $expected, built $actual" >&2; return 1; }
    echo "Release $actual · arm64 + x86_64"
}

case "$mode" in
    project) check_project; exit 0 ;;
    release) check_release; exit 0 ;;
    unit) options+=(-only-testing:"${name}Tests" -skip-testing:"${name}Tests/ViewerTests") ;;
    ui) options+=(-only-testing:"${name}Tests/ViewerTests") ;;
    asan) options+=(-only-testing:"${name}Tests" -enableAddressSanitizer YES) ;;
    tsan) options+=(-only-testing:"${name}Tests" -enableThreadSanitizer YES) ;;
    test) options+=(-only-testing:"${name}Tests" -enableCodeCoverage YES) ;;
    *) echo 'Usage: check.sh project|unit|ui|test|asan|tsan|release' >&2; exit 2 ;;
esac

result="$reports/$mode.xcresult"
rm -rf -- "$result"
rm -f -- "$reports/$mode.json"
if [[ "$mode" == test ]]; then rm -f -- "$reports/coverage.json"; fi
run_build -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
    -parallel-testing-enabled NO -resultBundlePath "$result" test
xcrun xcresulttool get test-results summary --path "$result" > "$reports/$mode.json"
jq '{passedTests,failedTests,skippedTests,totalTestCount}' "$reports/$mode.json"
jq -e '.passedTests > 0 and .failedTests == 0 and .skippedTests == 0' "$reports/$mode.json" >/dev/null

if [[ "$mode" == test ]]; then
    xcrun xccov view --report --json "$result" > "$reports/coverage.json"
    jq -e --arg app "$name.app" '
        .targets[] | select(.name == $app) |
        {name,coveredLines,executableLines,lineCoverage},
        (.executableLines > 0 and .lineCoverage >= 0.80)
    ' "$reports/coverage.json" || {
        echo 'Missing coverage or app line coverage below 80%.' >&2
        exit 1
    }
fi
