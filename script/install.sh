#!/usr/bin/env bash
set -euo pipefail

# 从已挂载的镜像复制。先在目标卷校验，再替换旧版，避免把两个版本合并。
name=CaCrFrameIsle
source_app=${1:?需要指定安装包中的应用}
dir=${INSTALL_DIR:-/Applications}
target="$dir/$name.app"
scripts=$(dirname "$0")
identity=$("$scripts/signing.sh" id)
if [[ ! -d "$dir" || ! -w "$dir" ]]; then
    echo "安装目录不存在或不可写，请检查 $dir。" >&2
    exit 1
fi

tmp=$(mktemp -d "$dir/.$name.XXXXXXXX")
installing=false
cleanup() {
    if [[ "$installing" == true ]]; then
        if [[ ! -e "$tmp/$name.app" && -e "$target" ]]; then
            mv "$target" "$tmp/failed.app"
        fi
        if [[ -d "$tmp/previous.app" ]]; then mv "$tmp/previous.app" "$target"; fi
    fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
ditto "$source_app" "$tmp/$name.app"
"$scripts/verify-app.sh" "$tmp/$name.app" "$identity"

# 在替换前检查目标。相对路径、尾斜杠或目录别名都可能指向同一可执行文件。
if [[ -L "$target" ]]; then
    echo "安装目标是符号链接，未替换 $target。" >&2
    exit 1
fi
if [[ -e "$target" ]]; then
    if ! codesign --verify --strict --all-architectures \
        -R="identifier \"com.cacr.frameisle\" and certificate leaf = H\"$identity\"" "$target"; then
        echo "原应用的标识或签名不匹配，未替换 $target。" >&2
        exit 1
    fi
    pids=$(pgrep -x "$name") || {
        [[ $? == 1 ]] || { echo '无法查询应用进程，已停止安装。' >&2; exit 1; }
    }
    while read -r pid; do
        [[ -n "$pid" ]] || continue
        executable=$(ps -ww -p "$pid" -o comm=) || { echo '无法核对进程路径，已停止安装。' >&2; exit 1; }
        if [[ "$executable" -ef "$target/Contents/MacOS/$name" ]]; then
            echo "请先退出 $name 再安装。未改动原应用。" >&2
            exit 1
        fi
    done <<<"$pids"
fi
installing=true
if [[ -e "$target" ]]; then mv "$target" "$tmp/previous.app"; fi
mv "$tmp/$name.app" "$target"
"$scripts/verify-app.sh" "$target" "$identity"
installing=false
echo "已安装到 $target"
