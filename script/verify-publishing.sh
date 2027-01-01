#!/usr/bin/env bash
# 只在临时仓库比较版本。发布演练使用本地替身，不访问 GitHub 或发布密钥。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
tmp=$(mktemp -d "$PWD/.build/publish-check.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

/usr/bin/ruby -ryaml <<'RUBY'
  workflow = YAML.load_file(".github/workflows/ci.yml")
  events = workflow["on"] || workflow[true]
  abort "发布触发条件错误" unless events == {"push"=>{"branches"=>["main"],"paths"=>["Config/Version.xcconfig"]}}
  jobs = workflow.fetch("jobs")
  release = jobs.fetch("release")
  abort "CI 只保留版本比较与直接发布，不再运行检查或测试" unless jobs.keys.sort == %w[release version]
  abort "版本比较未使用整次推送" unless jobs.fetch("version").fetch("steps").any? { |step|
    step.dig("env", "BEFORE") == "${{ github.event.before }}" && step["run"].include?("version.sh")
  }
  gate = "needs.version.outputs.changed"
  abort "发布必须依赖版本比较并检查版本递增" unless
    release.fetch("needs") == "version" && release.fetch("if").include?(gate)
  abort "版本回退只能跳过发布" unless
    jobs.fetch("version").fetch("outputs").fetch("increased") == '${{ steps.compare.outputs.increased }}' &&
    release.fetch("if").include?("needs.version.outputs.increased == 'true'")
  toolchain = "./script/verify-toolchain.sh"
  abort "发布须先核对托管 Xcode 27 工具链" unless
    release.fetch("runs-on") == "xcode-27" && release.fetch("steps")[1]["run"] == toolchain
  abort "发布权限错误" unless workflow["permissions"] == {"contents"=>"read"} &&
    release["environment"] == "release" && release["permissions"] == {"contents"=>"write"}
  abort "发布步骤顺序错误" unless release["steps"].map { |step| step["run"] }.compact ==
    [toolchain, "./script/package-distribution.sh", "./script/update.sh distribution", "make verify-update", "./script/publish-release.sh"]
RUBY

mkdir -p "$tmp"/{bin,Config,script}
cp script/{publish-release,version}.sh "$tmp/script/"
cd "$tmp"
unset GITHUB_REPOSITORY GITHUB_SHA GITHUB_REF GH_TOKEN GITHUB_TOKEN GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
git init --quiet
git config user.name '版本测试'
git config user.email 'version@example.invalid'
snapshot() {
    printf 'MARKETING_VERSION = %s\n' "$1" > Config/Version.xcconfig
    git add Config/Version.xcconfig
    git commit-tree "$(git write-tree)" -m '验证版本比较' "${@:2}"
}
old=$(snapshot 0.0.1)
next=$(snapshot 0.0.2 -p "$old")
snapshot '0.0.2  // 只改格式' -p "$next" >/dev/null
[[ $(./script/version.sh --dmg) == CaCrFrameIsle-0.0.2-macOS-arm64.dmg ]]
upgrade=$'changed=true\nincreased=true'
unchanged=$'changed=false\nincreased=false'
rollback=$'changed=true\nincreased=false'
[[ $(./script/version.sh "$old") == "$upgrade" && $(./script/version.sh "$next") == "$unchanged" ]]
[[ $(./script/version.sh 0000000000000000000000000000000000000000) == "$unchanged" ]]
nine=$(snapshot 0.0.9 -p "$next")
snapshot 0.0.10 -p "$nine" >/dev/null
[[ $(./script/version.sh "$nine") == "$upgrade" ]]
snapshot 0.0.1 -p "$next" >/dev/null
[[ $(./script/version.sh "$next") == "$rollback" && $(./script/version.sh "$old") == "$unchanged" ]]
if printf 'MARKETING_VERSION = bad\n' | ./script/version.sh --stdin 2>/dev/null; then exit 1; fi

export GITHUB_SHA=$old OTHER_SHA=$next
export PATH="$tmp/bin:$PATH" RUNNER_TEMP="$tmp"
prepare_assets() {
    version=$(./script/version.sh)
    dmg="CaCrFrameIsle-$version-macOS-arm64.dmg"
    directory="dist/updates/v$version"
    mkdir -p "$directory"
    touch "$directory/appcast.xml" "$directory/$dmg" "$directory/$dmg.sha256"
}
prepare_assets
for stub in bin/codesign script/update.sh script/release-notes.sh; do
    printf '#!/bin/bash\nexit 0\n' > "$stub"
done
cat > bin/git <<'STUB'
#!/bin/bash
case "$1" in
    status) exit 0 ;;
    rev-parse) echo "$GITHUB_SHA" ;;
    *) exit 2 ;;
esac
STUB
cat > bin/gh <<'STUB'
#!/bin/bash
set -eu
echo "$*" >> requests
retarget() {
    jq --arg sha "$OTHER_SHA" '.target_commitish=$sha' draft.json > moved.json
    mv moved.json draft.json
}
case "$*" in
    *contents/Config/Version*) if [[ $CASE == stale ]]; then echo 'MARKETING_VERSION = 0.0.2'; else cat Config/Version.xcconfig; fi ;;
    *compare/*) echo '{"status":"identical"}' ;;
    *matching-refs/*) if [[ $CASE == tag ]]; then echo '[{"ref":"refs/tags/v0.0.1"}]'; else echo '[]'; fi ;;
    *--paginate*)
        case $CASE in
            draft) echo '[{"tag_name":"v0.0.1","draft":true,"id":23}]' ;;
            higher) echo '[{"tag_name":"v0.0.0"}]'; echo '[{"tag_name":"v1.2.3","draft":false,"prerelease":false}]' ;;
            equivalent) echo '[{"tag_name":"v0.0.01","draft":false,"prerelease":false}]' ;;
            numeric) echo '[{"tag_name":"v0.0.2"},{"tag_name":"v0.0.9"}]' ;;
            preview) echo '[{"tag_name":"v2.0.0","draft":true},{"tag_name":"v3.0.0","prerelease":true}]' ;;
            late) if [[ -f draft.json ]]; then echo '[{"tag_name":"v0.1.0"}]'; else echo '[]'; fi ;;
            *) echo '[]' ;;
        esac
        if [[ -f draft.json ]]; then
            if [[ $CASE == movedLate ]]; then retarget; fi
            if [[ $CASE != unlisted ]]; then jq '[.]' draft.json; fi
        fi ;;
    *'--method POST'*) jq '. + {id:42, assets:[]}' > draft.json; cat draft.json ;;
    'release upload '*)
        [[ $CASE != upload ]] || exit 1
        shift 3
        [[ $# == 5 && $4 == --repo && $5 == cacr92/CaCrFrameIsle ]]
        for file in "$1" "$2" "$3"; do
            hash=$(shasum -a 256 "$file" | cut -d ' ' -f 1)
            [[ $CASE != digest ]] || hash=wrong
            jq -n --arg name "${file##*/}" --arg digest "sha256:$hash" '{name:$name,digest:$digest,size:0,state:"uploaded"}'
        done > assets.json
        jq --slurpfile files assets.json '.assets=$files' draft.json > uploaded.json
        mv uploaded.json draft.json
        if [[ $CASE == moved ]]; then retarget; fi ;;
    *'--method PATCH'*) jq '.draft=false' draft.json > published.json; cat published.json ;;
    *'--method DELETE'*) touch discarded ;;
    */releases/42) cat draft.json ;;
    */releases/latest) cat published.json ;;
    */git/ref/tags/v*) jq '{object:{sha:.target_commitish}}' published.json ;;
    *) exit 2 ;;
esac
STUB
chmod +x bin/* script/*.sh
[[ $(command -v gh) == "$tmp/bin/gh" ]]
export CASE
for CASE in stale tag draft higher equivalent late upload digest moved movedLate unlisted preview ok numeric; do
    rm -f draft.json published.json discarded
    if [[ $CASE == numeric ]]; then
        printf 'MARKETING_VERSION = 0.0.10\n' > Config/Version.xcconfig
        prepare_assets
    fi
    : > requests
    result=0
    ./script/publish-release.sh > "$CASE.log" 2>&1 || result=$?
    case $CASE in
        higher|equivalent|late) grep -q '高于所有正式版' "$CASE.log" || { cat "$CASE.log" requests; exit 1; } ;;
        moved|movedLate)
            jq -e --arg sha "$OTHER_SHA" '.draft and .target_commitish == $sha and (.assets | length == 3)' draft.json >/dev/null
            if [[ $result == 0 ]] || grep -Eq -- '--method (PATCH|DELETE)' requests; then
                echo "$CASE 修改目标提交后仍尝试发布或删除草稿。"
                cat "$CASE.log" requests
                exit 1
            fi
            pages=1
            if [[ $CASE == movedLate ]]; then pages=2; fi
            [[ $(grep -c -- '--paginate' requests) == "$pages" ]] || exit 1 ;;
        unlisted)
            [[ -f draft.json && $(grep -c -- '--paginate' requests) == 2 ]] || exit 1 ;;
    esac
    if [[ $CASE == ok || $CASE == preview || $CASE == numeric ]]; then
        if [[ $result != 0 ]] || ! grep -q -- '--method PATCH .*draft=false .*make_latest=true' requests ||
            ! grep -Eq -- "--method PATCH .* -f target_commitish=$GITHUB_SHA( |$)" requests ||
            grep -q -- '--method DELETE' requests; then cat "$CASE.log"; exit 1; fi
        jq -e --arg dmg "$dmg" '
            (.body | startswith("仅适用于搭载 Apple 芯片（ARM64）") and contains("shasum -a 256 -c " + $dmg + ".sha256")) and
            ([.assets[].name] | sort) == (["appcast.xml", $dmg, $dmg + ".sha256"] | sort)
        ' published.json >/dev/null || { echo '发布附件名称或校验命令未匹配 macOS ARM64 安装包。' >&2; exit 1; }
    else
        if [[ $result == 0 ]] || grep -q -- '--method PATCH' requests; then
            cat "$CASE.log" requests
            exit 1
        fi
        case $CASE in
            stale|tag|draft|higher|equivalent) ! grep -q -- '--method' requests || exit 1 ;;
            late|upload|digest) grep -q -- '--method DELETE .*/releases/42' requests || { cat "$CASE.log" requests; exit 1; } ;;
        esac
    fi
done
echo '版本门槛、云端直发、多提交推送、回退、正式版递增、草稿目标复核、格式变化、过期任务、同名保护、附件校验和草稿清理均已验证。'
