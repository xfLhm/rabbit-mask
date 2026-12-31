#!/bin/bash
# Restore the last known-good app retained by the automatic updater.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALLED="/Applications/兔子遮罩.app"
FEED="${HOME}/Library/Application Support/RabbitMask/Updates"
BACKUP="$FEED/Previous/兔子遮罩.app"

die() { printf 'restore_previous: 错误：%s\n' "$*" >&2; exit 1; }
say() { printf 'restore_previous: %s\n' "$*"; }

if pgrep -f '^/Applications/兔子遮罩\.app/Contents/MacOS/RabbitMask$' >/dev/null; then
  die "请先从菜单退出兔子遮罩，再恢复上一版本；脚本不会强制终止遮罩"
fi
[ -d "$BACKUP" ] || die "没有可恢复的上一版本：$BACKUP"
[ -f "$ROOT/signing/expected-requirement.txt" ] || die "缺少固定的签名要求"
REQUIREMENT="$(cat "$ROOT/signing/expected-requirement.txt")"
/usr/bin/codesign --verify --deep --strict -R="$REQUIREMENT" "$BACKUP" >/dev/null \
  || die "上一版本备份不满足当前固定签名要求，无法安全恢复"

STAGE="/Applications/.RabbitMask-Restore-$$.app"
cleanup() {
  if [ -d "$STAGE" ]; then
    /bin/rm -rf "$STAGE"
  fi
}
trap cleanup EXIT
/bin/rm -rf "$STAGE"
/usr/bin/ditto "$BACKUP" "$STAGE"
/usr/bin/codesign --verify --deep --strict -R="$REQUIREMENT" "$STAGE" >/dev/null \
  || die "复制后的回退版本未通过签名验证"

if [ -d "$INSTALLED" ]; then
  python3 "$ROOT/scripts/swap_apps.py" "$STAGE" "$INSTALLED"
  /bin/rm -rf "$STAGE"
else
  /bin/mv "$STAGE" "$INSTALLED"
fi
/usr/bin/codesign --verify --deep --strict -R="$REQUIREMENT" "$INSTALLED" >/dev/null \
  || die "回退后的签名校验失败"
say "已恢复上一版本。请重新打开兔子遮罩；固定签名未改变，无需重新授权。"
