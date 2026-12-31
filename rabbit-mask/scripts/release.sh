#!/bin/bash
# Build, test, sign, tag, push, and publish one RabbitMask release.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FEED="${HOME}/Library/Application Support/RabbitMask/Updates"
INSTALLED="/Applications/兔子遮罩.app"
PLIST="$ROOT/Resources/Info.plist"
RELEASE_COMMITTED=0

usage() {
  cat <<'EOF'
用法：
  scripts/release.sh <版本号> [更新说明]

示例：
  scripts/release.sh 0.3.1 "新增本地功能并修复遮挡体验"

脚本要求 main 分支工作区干净，且本地主线没有落后远端。它会运行测试、
使用固定签名构建、提交版本变更和标签、推送 GitHub，再把已签名更新发布到
本机更新源。应用没运行时会直接安装；正在运行或正在遮挡时由应用自行选择
安全时机切换。脚本绝不清理 TCC、重建签名证书或强制退出应用。
EOF
}

die() { printf 'release: 错误：%s\n' "$*" >&2; exit 1; }
say() { printf 'release: %s\n' "$*"; }

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi
[ "$#" -ge 1 ] || { usage >&2; exit 2; }
VERSION="$1"
NOTES="${2:-版本 ${VERSION}}"

[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || die "版本号必须是最多三段的数字，例如 0.3.1"
command -v python3 >/dev/null 2>&1 || die "找不到 python3，无法生成清单和执行原子交换"

cd "$ROOT"
[ "$(git branch --show-current)" = "main" ] || die "只能从 main 分支发布"
[ -z "$(git status --porcelain)" ] || die "工作区不干净：请先提交或清理改动，发布脚本不会替你提交功能代码"
git remote get-url origin >/dev/null 2>&1 || die "没有 origin 远端；请先关联 GitHub 仓库"
if git rev-parse --verify "refs/tags/v${VERSION}" >/dev/null 2>&1; then
  die "标签 v${VERSION} 已存在；请选择更高的版本号"
fi

./scripts/setup_signing.sh --check >/dev/null || die "固定签名身份校验失败"
git fetch --quiet origin main || die "无法从 GitHub 读取 main，尚未修改任何文件"
git merge-base --is-ancestor origin/main HEAD \
  || die "本地 main 不包含最新的 origin/main，请先同步，发布脚本不会覆盖远端提交"

CURRENT_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
CURRENT_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
python3 - "$CURRENT_VERSION" "$VERSION" <<'PY'
import sys

def parse(value):
    parts = value.split(".")
    if not 1 <= len(parts) <= 3 or any(not p.isdigit() for p in parts):
        raise SystemExit(f"版本号无效：{value}")
    return tuple(int(p) for p in parts) + (0,) * (3 - len(parts))

old, new = parse(sys.argv[1]), parse(sys.argv[2])
if new <= old:
    raise SystemExit(f"新版本 {sys.argv[2]} 必须高于当前 {sys.argv[1]}")
PY
NEW_BUILD=$((CURRENT_BUILD + 1))

cleanup() {
  if [ "$RELEASE_COMMITTED" -eq 0 ]; then
    git checkout -- Resources/Info.plist >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

say "更新版本 ${CURRENT_VERSION} (build ${CURRENT_BUILD}) → ${VERSION} (build ${NEW_BUILD})"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${NEW_BUILD}" "$PLIST"

say "使用固定签名构建"
./build.sh

say "运行自动测试"
./test.sh

ARCHIVE_NAME="RabbitMask-${VERSION}-${NEW_BUILD}.zip"
ARCHIVE_PATH="$ROOT/dist/$ARCHIVE_NAME"
rm -f "$ARCHIVE_PATH"
/usr/bin/ditto -c -k --keepParent "$ROOT/dist/兔子遮罩.app" "$ARCHIVE_PATH"
SHA256="$(shasum -a 256 "$ARCHIVE_PATH" | awk '{print $1}')"
MANIFEST_STAGE="$ROOT/.build/release-manifest.json"
python3 - "$VERSION" "$NEW_BUILD" "$ARCHIVE_NAME" "$SHA256" "$NOTES" > "$MANIFEST_STAGE" <<'PY'
import json
import sys

version, build, archive, sha256, notes = sys.argv[1:6]
print(json.dumps({
    "schema": 1,
    "version": version,
    "build": int(build),
    "bundleID": "local.rabbitmask",
    "minimumSystemVersion": "14.0",
    "archive": archive,
    "sha256": sha256,
    "notes": notes,
}, ensure_ascii=False, indent=2, sort_keys=True))
PY

say "提交版本并打标签"
git add Resources/Info.plist
git commit -q -m "chore(release): v${VERSION} (build ${NEW_BUILD})"
git tag -a "v${VERSION}" -m "$NOTES"
RELEASE_COMMITTED=1

say "推送 main 和标签到 GitHub"
git push origin main
git push origin "v${VERSION}"

say "发布到本机已签名的更新源"
mkdir -p "$FEED"
chmod 700 "$FEED"
cp "$ARCHIVE_PATH" "$FEED/$ARCHIVE_NAME.tmp"
chmod 600 "$FEED/$ARCHIVE_NAME.tmp"
mv -f "$FEED/$ARCHIVE_NAME.tmp" "$FEED/$ARCHIVE_NAME"
cp "$MANIFEST_STAGE" "$FEED/manifest.json.tmp"
chmod 600 "$FEED/manifest.json.tmp"
mv -f "$FEED/manifest.json.tmp" "$FEED/manifest.json"

if pgrep -f '^/Applications/兔子遮罩\.app/Contents/MacOS/RabbitMask$' >/dev/null; then
  say "应用正在运行；新版本已进入更新源，由应用在未遮挡时自动切换"
else
  say "应用未运行；验证并直接安装到 ${INSTALLED}"
  ./scripts/install_release.sh "$ROOT/dist/兔子遮罩.app"
fi

rm -rf "$ROOT/dist/兔子遮罩.app"
say "完成：v${VERSION} (build ${NEW_BUILD}) 已推送到 GitHub 并发布到本机"
say "更新包：${ARCHIVE_PATH}"
