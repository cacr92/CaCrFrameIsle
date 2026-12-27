#!/usr/bin/env bash
# 不联网发布。检查阶段仅使用一次性测试密钥，正式签名只使用本项目的钥匙串条目。
set -euo pipefail
cd "$(dirname "$0")/.."

mode=${1:-update}
version=$(./script/version.sh)
dmg="CaCrFrameIsle-$version.dmg"
account=com.cacr.frameisle
releases=https://github.com/cacr92/CaCrFrameIsle/releases
public_key=$(plutil -extract SUPublicEDKey raw -o - CaCrFrameIsle/Resources/Info.plist)
output="dist/updates/v$version"
tools="$PWD/.build/SourcePackages/artifacts/sparkle/Sparkle/bin"

verify_update() {
    xcrun swift script/VerifyUpdate.swift "$1" "$version" "$public_key" || return 1
    (cd "$1" && shasum -a 256 "$dmg" | cmp - "$dmg.sha256")
}

case "$mode" in
    verify-update) verify_update "$output"; exit 0 ;;
    update)
        ./script/package.sh package
        if ! key=$("$tools/generate_keys" --account "$account" -p) || [[ "$key" != "$public_key" ]]; then
            echo '缺少与应用公钥对应的 Sparkle 更新签名身份，已停止生成清单。' >&2
            exit 1
        fi
        ;;
    sample) ;;
    *) echo '请使用 make update 或 make verify-update。' >&2; exit 2 ;;
esac

work=$(mktemp -d "$PWD/.build/appcast.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
if [[ "$mode" == sample ]]; then
    # 测试密钥只经标准输入传给签名工具，不写入文件、命令行或钥匙串。
    pair=$(xcrun swift -e 'import Foundation; import CryptoKit
        let key = Curve25519.Signing.PrivateKey()
        print(key.publicKey.rawRepresentation.base64EncodedString(), key.rawRepresentation.base64EncodedString())')
    public_key=${pair%% *}
    printf 'sample media viewer' > "$work/$dmg"
    (cd "$work" && shasum -a 256 "$dmg" > "$dmg.sha256")
else
    cp "dist/$dmg" "dist/$dmg.sha256" "$work/"
fi

sign_update() {
    if [[ "$mode" == sample ]]; then
        printf '%s\n' "${pair#* }" | "$tools/sign_update" --ed-key-file - "$@"
    else
        "$tools/sign_update" --account "$account" "$@"
    fi
}

# 直接签署已经只读挂载校验过的 DMG，避免重新挂载或混入上次发布的文件。
minimum=$(plutil -extract LSMinimumSystemVersion raw -o - .build/Build/Products/Release/CaCrFrameIsle.app/Contents/Info.plist)
attributes=$(sign_update "$work/$dmg")
notes=$(awk -v version="$version" '
    /^## / { section = $2; next }
    section == version || section == "未发布" {
        sub(/^### /, "")
        notes[section] = notes[section] $0 "\n"
    }
    END { printf "%s", notes[version] ? notes[version] : notes["未发布"] }
' CHANGELOG.md | jq -Rs -r '@html')
cat > "$work/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>CaCrFrameIsle</title>
    <sparkle:bundleIdentifier>$account</sparkle:bundleIdentifier>
    <item>
      <title>CaCrFrameIsle $version</title>
      <link>$releases/tag/v$version</link>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <description sparkle:format="plain-text">$notes</description>
      <enclosure url="$releases/download/v$version/$dmg" type="application/octet-stream" $attributes />
    </item>
  </channel>
</rss>
EOF
sign_update "$work/appcast.xml"
verify_update "$work"

if [[ "$mode" == sample ]]; then
    sign_update --verify "$work/appcast.xml"
    # 内容变更但长度不变，防止只检查大小或只检查外层清单。
    sed -i '' 's|<title>CaCrFrameIsle</title>|<title>CaCrFrameIslx</title>|' "$work/appcast.xml"
    if verify_update "$work" >"$work/error" 2>&1 || ! grep -q '清单签名无效' "$work/error"; then exit 1; fi
    sed -i '' 's|<title>CaCrFrameIslx</title>|<title>CaCrFrameIsle</title>|' "$work/appcast.xml"
    printf 'sample media vieweX' > "$work/$dmg"
    if verify_update "$work" >"$work/error" 2>&1 || ! grep -q '磁盘映像大小或签名无效' "$work/error"; then exit 1; fi
    echo '更新签名样本已验证，清单与安装包篡改均被拒绝。'
    exit 0
fi

mkdir -p "$output"
mv -f "$work/$dmg" "$work/$dmg.sha256" "$work/appcast.xml" "$output/"
echo "更新附件已生成到 $output，未上传或发布。"
