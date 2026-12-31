#!/bin/bash
# Validate and install an already-built stable-signed app while RabbitMask is closed.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_APP="${1:?需要已构建的 .app 路径}"
INSTALLED="/Applications/兔子遮罩.app"
FEED="${HOME}/Library/Application Support/RabbitMask/Updates"

die() { printf 'install_release: 错误：%s\n' "$*" >&2; exit 1; }
say() { printf 'install_release: %s\n' "$*"; }

[ -d "$SOURCE_APP" ] || die "找不到待安装的应用：$SOURCE_APP"
if pgrep -f '^/Applications/兔子遮罩\.app/Contents/MacOS/RabbitMask$' >/dev/null; then
  die "兔子遮罩正在运行；不能直接替换，请退出应用后重试，或交给自动更新处理"
fi
[ -f "$ROOT/signing/expected-requirement.txt" ] || die "缺少固定的签名要求"
REQUIREMENT="$(cat "$ROOT/signing/expected-requirement.txt")"
/usr/bin/codesign --verify --deep --strict -R="$REQUIREMENT" "$SOURCE_APP" >/dev/null \
  || die "待安装应用不满足固定签名要求"

mkdir -p "$FEED/Previous"
chmod 700 "$FEED" "$FEED/Previous"
STAGE_PARENT="$(dirname "$INSTALLED")"
STAGE="$STAGE_PARENT/.RabbitMask-Release-$$.app"
cleanup() {
  if [ -d "$STAGE" ]; then
    /bin/rm -rf "$STAGE"
  fi
}
trap cleanup EXIT

if [ -d "$INSTALLED" ]; then
  /bin/rm -rf "$FEED/Previous/兔子遮罩.app"
  /usr/bin/ditto "$INSTALLED" "$FEED/Previous/兔子遮罩.app"
  say "已保存当前版本作为回退备份"
fi

/bin/rm -rf "$STAGE"
/usr/bin/ditto "$SOURCE_APP" "$STAGE"
/usr/bin/codesign --verify --deep --strict -R="$REQUIREMENT" "$STAGE" >/dev/null \
  || die "复制后的待安装应用未通过签名验证"

if [ -d "$INSTALLED" ]; then
  python3 "$ROOT/scripts/swap_apps.py" "$STAGE" "$INSTALLED"
  /bin/rm -rf "$STAGE"
else
  /bin/mv "$STAGE" "$INSTALLED"
fi

[ -d "$INSTALLED" ] || die "安装后找不到应用"
/usr/bin/codesign --verify --deep --strict -R="$REQUIREMENT" "$INSTALLED" >/dev/null \
  || die "安装后的签名校验失败"
say "安装完成：${INSTALLED}"
