#!/usr/bin/env bash
# 发布签名只在临时钥匙串中进行。验证、调试和本机安装均不使用这个入口。
set +x
set -euo pipefail
umask 077
certificate=${RELEASE_CERTIFICATE_P12:?缺少发布证书}
password=${RELEASE_CERTIFICATE_PASSWORD:?缺少证书密码}
unset RELEASE_CERTIFICATE_P12 RELEASE_CERTIFICATE_PASSWORD
cd "$(dirname "$0")/.."

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/frameisle-signing.XXXXXXXX")
keychain="$work/release.keychain-db"
cleanup() {
    if [[ -f "$keychain" ]]; then
        security delete-keychain "$keychain"
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT
printf '%s' "$certificate" | /usr/bin/base64 -D > "$work/identity.p12"
unset certificate
pass=$(/usr/bin/openssl rand -base64 32)
security create-keychain -p "$pass" "$keychain"
security set-keychain-settings -lut 1800 "$keychain"
security unlock-keychain -p "$pass" "$keychain"
security import "$work/identity.p12" -f pkcs12 -k "$keychain" -P "$password" -x -T /usr/bin/codesign
unset password
security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$keychain" >/dev/null
unset pass
./script/package.sh distribution "$keychain"
