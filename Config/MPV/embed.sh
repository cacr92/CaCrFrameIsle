#!/usr/bin/env bash
set -euo pipefail
root="$SRCROOT/Config/MPV"
cache="$BUILD_DIR/../FrameIsle-MPV"
if [[ "${FRAMEISLE_BUILD_ONLY:-}" == YES ]]; then cache="$SRCROOT/dist/dependencies/MPV"; fi
"$root/prepare.sh" "$cache"
dest="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
mkdir -p "$dest"
while read -r _ name; do
    input="$cache/$name"
    archs=$(lipo -archs "$input")
    [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || exit 1
    cp -X "$input" "$dest/$name"
    codesign -f -s "${EXPANDED_CODE_SIGN_IDENTITY:--}" --options runtime --timestamp=none "$dest/$name"
done < "$root/libraries.sha256"
