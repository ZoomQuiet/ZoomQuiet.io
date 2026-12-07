#!/usr/bin/env bash
# 一键发布 1001 夜导图到 Cloudflare Workers Assets (1001.zoomquiet.io)
#
#   ./publish.sh            # 构建三张图 → 暂存到资产目录 → wrangler deploy → 线上校验
#   ASSET_DIR=... ./publish.sh   # 覆盖资产目录 (若指到仓内, 需在 .gitignore 中忽略)
#
# 依赖: graphviz(dot/twopi/sfdp)、uv、npx(wrangler)
# 凭据: $CLOUDFLARE_API_TOKEN, 或 ~/.cloudflare/cf10la-deploy.token
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ASSET_DIR="${ASSET_DIR:-$HERE/publish}"

WRANGLER_CONFIG="${WRANGLER_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/1001-zoomquiet-io/wrangler.jsonc}"
TOKEN_FILE="${TOKEN_FILE:-$HOME/.cloudflare/cf10la-deploy.token}"
SITE="${SITE:-https://1001.zoomquiet.io}"

say() { printf '\n== %s\n' "$*"; }

for _tool in dot twopi sfdp uv npx; do
  command -v "$_tool" >/dev/null 2>&1 || { echo "缺少命令: $_tool" >&2; exit 1; }
done
[ -f "$WRANGLER_CONFIG" ] || { echo "缺少 wrangler 配置: $WRANGLER_CONFIG" >&2; exit 1; }

# 1) 构建: 主图(dot) + 两个变体
say "构建图谱 (dot / twopi / sfdp)"
uv run invoke exp
twopi ns1001.dot -Tsvg_inline -o _jpg/index.twopi.html
sfdp  ns1001.dot -Tsvg_inline -o _jpg/index.sfdp.html

# 2) 暂存到资产目录: 只保留 3 个 html
say "暂存到 $ASSET_DIR"
mkdir -p "$ASSET_DIR"
rm -f "$ASSET_DIR"/*.html
cp _jpg/index.svg.html   "$ASSET_DIR/index.html"
cp _jpg/index.twopi.html "$ASSET_DIR/index.twopi.html"
cp _jpg/index.sfdp.html  "$ASSET_DIR/index.sfdp.html"

case "$ASSET_DIR" in
  "$HERE"/*)
    # 资产目录在仓库内: 必须已被 .gitignore 覆盖, 否则产物会被误提交
    git check-ignore -q "$ASSET_DIR" || {
      echo "资产目录在仓库内但未被 .gitignore 覆盖: $ASSET_DIR" >&2; exit 1; }
    ;;
esac

# 3) 发布
say "wrangler deploy"
export CLOUDFLARE_API_TOKEN="${CLOUDFLARE_API_TOKEN:-$(cat "$TOKEN_FILE")}"
npx -y wrangler deploy --config "$WRANGLER_CONFIG"

# 4) 校验: 线上 md5 == 本地 md5, 且 YouTube 链接热区存在
say "校验线上"
_rc=0
for _f in index.html index.twopi.html index.sfdp.html; do
  _local_md5="$(md5sum "$ASSET_DIR/$_f" | cut -d' ' -f1)"
  _online_md5="$(curl -sL "$SITE/$_f" | md5sum | cut -d' ' -f1)"
  if [ "$_local_md5" = "$_online_md5" ]; then
    echo "  OK   $_f  $_local_md5"
  else
    echo "  FAIL $_f  local=$_local_md5 online=$_online_md5" >&2
    _rc=1
  fi
done
_href="$(curl -sL "$SITE/index.html" | grep -c 'xlink:href="https://youtu.be/' || true)"
echo "  链接热区 xlink:href = $_href"

exit "$_rc"
