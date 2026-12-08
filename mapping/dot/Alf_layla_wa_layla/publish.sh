#!/usr/bin/env bash
# 一键发布 1001 夜导图到 Cloudflare Workers Assets (1001.zoomquiet.io)
#
#   ./publish.sh                    # 构建三张图 → 暂存到资产目录 → wrangler deploy → 线上校验
#   ./publish.sh --dry-run          # 只构建 + 暂存 + 预览将要部署的差异, 不发布
#   ./publish.sh --assets-dir PATH  # 覆盖资产目录 (优先于 ASSET_DIR)
#   ./publish.sh --help             # 用法
#
# 环境变量: ASSET_DIR(资产目录, 默认 $XDG_DATA_HOME/1001-zoomquiet-io/assets, 必须在仓库外)、
#           WRANGLER_CONFIG、TOKEN_FILE、SITE
#
# 依赖: graphviz(dot/twopi/sfdp)、uv、npx(wrangler, 仅发布时需要)
# 凭据: $CLOUDFLARE_API_TOKEN, 或 ~/.cloudflare/cf10la-deploy.token
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"

ASSET_DIR="${ASSET_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/1001-zoomquiet-io/assets}"
WRANGLER_CONFIG="${WRANGLER_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/1001-zoomquiet-io/wrangler.jsonc}"
TOKEN_FILE="${TOKEN_FILE:-$HOME/.cloudflare/cf10la-deploy.token}"
SITE="${SITE:-https://1001.zoomquiet.io}"

DRY_RUN=0
usage() {
  sed -n '2,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    -n|--dry-run) DRY_RUN=1 ;;
    -h|--help) usage ;;
    --assets-dir)
      [ -n "${2:-}" ] || { echo "--assets-dir 需要路径" >&2; exit 2; }
      ASSET_DIR="$2"; shift ;;
    --assets-dir=*)
      ASSET_DIR="${1#*=}"
      [ -n "$ASSET_DIR" ] || { echo "--assets-dir 需要路径" >&2; exit 2; } ;;
    *) echo "未知参数: $1 (试试 --help)" >&2; exit 2 ;;
  esac
  shift
done

say() { printf '\n== %s\n' "$*"; }

for _tool in dot twopi sfdp uv; do
  command -v "$_tool" >/dev/null 2>&1 || { echo "缺少命令: $_tool" >&2; exit 1; }
done

# 资产目录必须在仓库外: 否则 wrangler 会把仓内产物当资产上传, 也易误提交
_assets_abs="$(realpath -m "$ASSET_DIR")"
case "$_assets_abs" in
  "$HERE"|"$HERE"/*)
    echo "资产目录必须在仓库外: $_assets_abs" >&2; exit 1 ;;
esac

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

# 3) 预览: 本地产物 vs 线上现状 (只读, 不改线上)
say "预览将要部署的内容"
_rc=0
for _f in index.html index.twopi.html index.sfdp.html; do
  _local_md5="$(md5sum "$ASSET_DIR/$_f" | cut -d' ' -f1)"
  _online_md5="$(curl -sL "$SITE/$_f" | md5sum | cut -d' ' -f1)"
  if [ "$_local_md5" = "$_online_md5" ]; then
    echo "  无变化 $_f  $_local_md5"
  else
    echo "  有更新 $_f  local=$_local_md5 online=$_online_md5"
  fi
done

if [ "$DRY_RUN" -eq 1 ]; then
  say "DRY RUN: 未发布 (跳过 wrangler deploy), 产物已就位于 $ASSET_DIR"
  exit "$_rc"
fi

# 4) 发布
command -v npx >/dev/null 2>&1 || { echo "缺少命令: npx (发布需要)" >&2; exit 1; }
[ -f "$WRANGLER_CONFIG" ] || { echo "缺少 wrangler 配置: $WRANGLER_CONFIG" >&2; exit 1; }
_cfg_assets="$(sed -n 's/.*"directory"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$WRANGLER_CONFIG" | head -n1)"
if [ -n "$_cfg_assets" ] && [ "$_cfg_assets" != "$_assets_abs" ]; then
  echo "wrangler 配置的 assets.directory 与 ASSET_DIR 不一致: $_cfg_assets vs $_assets_abs" >&2
  exit 1
fi
say "wrangler deploy"
export CLOUDFLARE_API_TOKEN="${CLOUDFLARE_API_TOKEN:-$(cat "$TOKEN_FILE")}"
npx -y wrangler deploy --config "$WRANGLER_CONFIG"

# 5) 校验: 线上 md5 == 本地 md5, 且 YouTube 链接热区存在
say "校验线上"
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
