#!/usr/bin/env bash
# 发布当前提交的三个已签名附件。先验证草稿，绝不修改已有的标签、草稿或正式版。
set -euo pipefail
cd "$(dirname "$0")/.."

repo=cacr92/CaCrFrameIsle
api="repos/$repo"
sha=$(git rev-parse HEAD)
version=$(./script/version.sh)
tag="v$version"
directory="dist/updates/$tag"
dmg=$(./script/version.sh --dmg)
files=("$directory/appcast.xml" "$directory/$dmg" "$directory/$dmg.sha256")

fail() { echo "$*" >&2; exit 1; }
[[ ${GITHUB_REPOSITORY:-$repo} == "$repo" && ${GITHUB_SHA:-$sha} == "$sha" &&
    ${GITHUB_REF:-refs/heads/main} == refs/heads/main ]] || fail '发布仓库、分支或提交不匹配。'
[[ -z $(git status --porcelain --untracked-files=all) ]] || fail '请使用干净的发布提交。'
./script/update.sh verify-update
codesign --verify --strict "$directory/$dmg"

# 允许构建期间出现不改版本的普通提交。下一版本已进入 main 时，过期任务不能接管 latest。
check_target() {
    local current own
    own=${1:-}
    current=$(gh api -H 'Accept: application/vnd.github.raw+json' \
        "$api/contents/Config/Version.xcconfig?ref=main" | ./script/version.sh --stdin)
    [[ "$current" == "$version" ]] || fail "main 已是 $current，停止发布 $tag。"
    gh api "$api/compare/$sha...main" | jq -e '.status == "identical" or .status == "ahead"' >/dev/null ||
        fail '发布提交不在 main 的历史中。'
    gh api "$api/git/matching-refs/tags/$tag" | jq -e --arg ref "refs/tags/$tag" 'all(.[]; .ref != $ref)' >/dev/null ||
        fail "无法确认 $tag 可用，禁止覆盖已有标签。"
    # 回退也会触发构建检查，但不能把更新渠道降级。上传后再次核对，只放行本轮草稿。
    gh api --paginate "$api/releases?per_page=100" |
        jq -se --arg tag "$tag" --arg own "$own" --arg sha "$sha" '
            def version: ltrimstr("v") | split(".") | map(tonumber);
            ($tag | version) as $target |
            length > 0 and all(.[]; type == "array") and
            ([.[][] | select(.tag_name == $tag)] |
                if $own == "" then length == 0
                else length == 1 and (.[0] | .draft == true and (.id | tostring) == $own and .target_commitish == $sha)
                end) and
            all(.[][];
                if .draft or .prerelease or (.tag_name | test("^v[0-9]+[.][0-9]+[.][0-9]+$") | not) then true
                else (.tag_name | version) < $target end)
        ' >/dev/null || fail "无法确认 $tag 的草稿目标或版本，请使用未发布过且高于所有正式版的版本号。"
}

check_target

work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/frameisle-publish.XXXXXXXX")
draft=
cleanup() {
    # 失败时只清理本次创建、仍为草稿且指向相同提交的记录。绝不删除标签或已发布版本。
    if [[ -n "$draft" ]] && gh api "$api/releases/$draft" | jq -e --arg sha "$sha" --arg tag "$tag" \
        '.draft and .tag_name == $tag and .target_commitish == $sha' >/dev/null; then
        gh api --method DELETE "$api/releases/$draft" >/dev/null || echo '未能清理本次发布草稿。' >&2
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT
for file in "${files[@]}"; do
    hash=$(shasum -a 256 "$file" | cut -d ' ' -f 1)
    jq -n --arg name "${file##*/}" --arg digest "sha256:$hash" --argjson size "$(wc -c < "$file")" \
        '{name:$name, digest:$digest, size:$size, state:"uploaded"}'
done > "$work/expected.json"

verify_assets() {
    jq -e --slurpfile expected "$work/expected.json" --arg tag "$tag" --arg sha "$sha" \
        --argjson id "$draft" --argjson pending "$1" '
        .id == $id and .tag_name == $tag and .draft == $pending and .prerelease == false and
        ($pending == false or .target_commitish == $sha) and
        ([.assets[] | {name, digest, size, state}] | sort_by(.name)) == ($expected | sort_by(.name))
    ' >/dev/null
}

{
    echo '仅适用于搭载 Apple 芯片（ARM64）且运行 macOS 14 或更高版本的 Mac。'
    echo
    echo '本版本使用项目自签名证书，未经过 Apple 公证。DMG 和更新清单另有 Sparkle 签名。'
    echo
    echo "下载 \`$dmg\` 和同名校验文件后，可运行 \`shasum -a 256 -c $dmg.sha256\` 核对安装包。"
    echo
    ./script/release-notes.sh
} > "$work/notes.md"
draft=$(jq -n --arg tag "$tag" --arg sha "$sha" --rawfile body "$work/notes.md" \
    '{tag_name:$tag, target_commitish:$sha, name:("CaCrFrameIsle "+$tag), body:$body, draft:true, prerelease:false}' |
    gh api --method POST "$api/releases" --input - |
    jq -er --arg tag "$tag" --arg sha "$sha" 'select(.draft and .tag_name == $tag and .target_commitish == $sha) | .id | numbers')
gh release upload "$tag" "${files[@]}" --repo "$repo"
gh api "$api/releases/$draft" | verify_assets true || fail '草稿的目标提交、发布属性或附件信息不符。'
check_target "$draft"
gh api --method PATCH "$api/releases/$draft" -f target_commitish="$sha" -F draft=false -f make_latest=true | verify_assets false
gh api "$api/releases/latest" | verify_assets false || fail '请核对 GitHub 最新正式版。'
gh api "$api/git/ref/tags/$tag" | jq -e --arg sha "$sha" '.object.sha == $sha' >/dev/null
draft=
echo "已发布 https://github.com/$repo/releases/tag/$tag"
