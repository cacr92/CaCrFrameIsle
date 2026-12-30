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
    # 原始通用库保留在校验缓存中，应用副本只嵌入 arm64。
    lipo "$input" -thin arm64 -output "$dest/$name"
    codesign -f -s "${EXPANDED_CODE_SIGN_IDENTITY:--}" --options runtime --timestamp=none "$dest/$name"
done < "$root/libraries.sha256"
