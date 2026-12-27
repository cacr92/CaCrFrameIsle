#!/usr/bin/env bash
set -euo pipefail

name='CaCrFrameIsle Self-Signed'
keychain="$HOME/Library/Keychains/login.keychain-db"

# 自签名身份也在完整列表中。只列受信任的身份会漏掉它，仅查证书又无法确认有私钥。
identity() {
    security find-identity -p codesigning "$keychain" |
        awk -F '"' -v name="$name" '
            /Valid identities only/ { exit }
            $2 == name { split($1, fields, " "); print fields[2] }
        '
}

create_identity() {
    umask 077
    tmp=$(mktemp -d)
    trap 'rm -rf -- "$tmp"' EXIT
    # 使用系统自带的 LibreSSL，临时密钥和导入包均加密，导入后只在登录钥匙串中保留私钥。
    password=$(/usr/bin/openssl rand -base64 32)
    export password
    /usr/bin/openssl req -x509 -newkey rsa:3072 -sha256 -days 3650 \
        -subj "/CN=$name/O=CaCrFrameIsle" \
        -addext "basicConstraints=critical,CA:false" \
        -addext "keyUsage=critical,digitalSignature" \
        -addext "extendedKeyUsage=critical,codeSigning" \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -passout env:password
    /usr/bin/openssl pkcs12 -export -descert -name "$name" \
        -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -out "$tmp/identity.p12" \
        -passin env:password -passout env:password
    security import "$tmp/identity.p12" -k "$keychain" -P "$password" -x -T /usr/bin/codesign
    unset password
}

case "${1:-}" in
    setup|id) ;;
    release-id)
        name='CaCrFrameIsle Release'
        keychain=${2:?缺少发布专用钥匙串}
        [[ -f "$keychain" ]] || exit 1
        ;;
    *) echo '请指定 setup、id 或 release-id。' >&2; exit 2 ;;
esac

fingerprint=$(identity)
if [[ -z "$fingerprint" && "$1" == setup ]]; then
    if security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
        echo "同名证书缺少可用签名身份，请在钥匙串中核对私钥。未覆盖原证书。" >&2
        exit 1
    fi
    create_identity
    fingerprint=$(identity)
fi
if [[ ! "$fingerprint" =~ ^[[:xdigit:]]{40}$ ]]; then
    if [[ "$1" == release-id ]]; then
        echo "发布钥匙串中需要唯一的 $name 签名身份。" >&2
        exit 1
    fi
    echo "需要唯一的 $name 签名身份。首次使用请运行 make setup-signing。" >&2
    exit 1
fi
# 同名证书不一定都有私钥。只接受唯一的证书，并用同一份证书核对有效期和身份指纹。
cert=$(security find-certificate -a -c "$name" -p "$keychain")
if [[ $(grep -c '^-----BEGIN CERTIFICATE-----' <<<"$cert") != 1 ]]; then
    echo "找不到唯一的 $name 证书，请在登录钥匙串中核对。" >&2
    exit 1
fi
if ! cert_id=$(/usr/bin/openssl x509 -noout -checkend 0 -sha1 -fingerprint <<<"$cert" |
    awk -F= '/Fingerprint=/ { gsub(/:/, "", $2); print $2 }') || [[ "$cert_id" != "$fingerprint" ]]; then
    echo "签名证书已过期、无法读取或与身份不匹配，请在登录钥匙串中核对 $name。" >&2
    exit 1
fi
if [[ "$1" != setup ]]; then
    echo "$fingerprint"
else
    echo "登录钥匙串中的签名身份已就绪 · $name"
fi
