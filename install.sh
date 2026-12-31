#!/bin/bash
# Install RabbitMask from a pinned, public source release on the current Mac.
# This is a separate, local source-install channel; it never changes the
# signed-release or local auto-update flow in the main repository.
set -euo pipefail

SOURCE_REPO="https://github.com/xfLhm/rabbit-mask.git"
SOURCE_TAG="v0.3.4"
SOURCE_COMMIT="34c1807292d2a6d69648b19c799d964e931d885a"
DEFAULT_INSTALL_ROOT="/Applications"
APP_NAME="兔子遮罩.app"

say() { printf 'rabbitmask-ai-install: %s\n' "$*"; }
die() { printf 'rabbitmask-ai-install: 错误：%s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
用法：
  ./install.sh

从公开源码标签 v0.3.3 在 Apple 芯片 Mac 本机构建并安装“兔子遮罩”，
固定安装到 /Applications/兔子遮罩.app。脚本只做首次安装，不覆盖已有应用。

需要：macOS 14 或更新版本、Apple 芯片、Git、Command Line Tools。
不需要：账号、GitHub 令牌、签名证书、系统安全设置更改或 sudo。

脚本不会自动打开应用，也不会替你授予 macOS 权限或设置 PIN。
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi
if [ "$#" -ne 0 ]; then
  usage >&2
  exit 2
fi

INSTALL_ROOT="$DEFAULT_INSTALL_ROOT"
if [ "${RABBITMASK_TEST_MODE:-0}" = "1" ]; then
  # These overrides exist only for the branch's isolated tests. Normal installs
  # ignore them and always use the pinned source and /Applications.
  INSTALL_ROOT="${RABBITMASK_TEST_INSTALL_ROOT:-$INSTALL_ROOT}"
  SOURCE_REPO="${RABBITMASK_TEST_SOURCE_REPO:-$SOURCE_REPO}"
  SOURCE_TAG="${RABBITMASK_TEST_SOURCE_TAG:-$SOURCE_TAG}"
  SOURCE_COMMIT="${RABBITMASK_TEST_SOURCE_COMMIT:-$SOURCE_COMMIT}"
  say "测试模式：安装根目录为 ${INSTALL_ROOT}"
fi

case "$INSTALL_ROOT" in
  /*) ;;
  *) die "安装目录必须是绝对路径：${INSTALL_ROOT}" ;;
esac

DEST="${INSTALL_ROOT}/${APP_NAME}"
TMP_BASE="${TMPDIR:-/tmp}"
TMP_BASE="${TMP_BASE%/}"
WORK=""
STAGE_PARENT=""

cleanup() {
  local status=$?
  if [ -n "${STAGE_PARENT:-}" ] && [ -d "$STAGE_PARENT" ]; then
    case "$STAGE_PARENT" in
      "${INSTALL_ROOT}"/.RabbitMask-AI-Install.*) /bin/rm -rf "$STAGE_PARENT" ;;
    esac
  fi
  if [ -n "${WORK:-}" ] && [ -d "$WORK" ]; then
    case "$WORK" in
      "${TMP_BASE}"/rabbitmask-ai-install.*) /bin/rm -rf "$WORK" ;;
    esac
  fi
  exit "$status"
}
trap cleanup EXIT

say "检查系统与工具"
[ "$(uname -s)" = "Darwin" ] || die "这个安装方式只支持 macOS。"
ARCH="$(uname -m)"
[ "$ARCH" = "arm64" ] || die "这个安装分支只支持 Apple 芯片（arm64），当前架构为 ${ARCH}。"
command -v sw_vers >/dev/null 2>&1 || die "找不到 sw_vers，无法确认 macOS 版本。"
MACOS_VERSION="$(sw_vers -productVersion 2>/dev/null || true)"
MACOS_MAJOR="${MACOS_VERSION%%.*}"
case "$MACOS_MAJOR" in
  ''|*[!0-9]*) die "无法读取 macOS 版本。" ;;
esac
[ "$MACOS_MAJOR" -ge 14 ] || die "需要 macOS 14 或更新版本；当前为 ${MACOS_VERSION}。"

for TOOL in git xcrun; do
  command -v "$TOOL" >/dev/null 2>&1 || die "缺少 ${TOOL}。请先安装 Command Line Tools，然后重试。"
done
if ! xcrun --find clang >/dev/null 2>&1; then
  die "Command Line Tools 不可用。请先完成 xcode-select --install，然后重试。"
fi
SDK_PATH="$(xcrun --show-sdk-path 2>/dev/null || true)"
[ -n "$SDK_PATH" ] && [ -d "$SDK_PATH" ] || die "找不到可用的 macOS SDK。请检查 Command Line Tools。"
for TOOL in codesign ditto git mv rm; do
  command -v "$TOOL" >/dev/null 2>&1 || die "找不到必要工具：${TOOL}。"
done

[ -d "$INSTALL_ROOT" ] || die "安装目录不存在：${INSTALL_ROOT}"
if [ -e "$DEST" ]; then
  die "已经安装“${DEST}”。这个脚本只做首次安装，不会覆盖、删除或升级已有应用。"
fi
if command -v pgrep >/dev/null 2>&1 && pgrep -f '/Contents/MacOS/RabbitMask' >/dev/null 2>&1; then
  die "检测到“兔子遮罩”正在运行。请先退出应用，再重新运行安装。"
fi
[ -w "$INSTALL_ROOT" ] || die "当前用户不能写入 ${INSTALL_ROOT}。脚本不会使用 sudo；请由你决定如何给这个目录写权限。"

WORK="$(mktemp -d "${TMP_BASE}/rabbitmask-ai-install.XXXXXX")"
chmod 700 "$WORK"
SRC="${WORK}/source"

say "拉取公开源码 ${SOURCE_TAG}"
if ! git clone --quiet --depth 1 --branch "$SOURCE_TAG" "$SOURCE_REPO" "$SRC"; then
  die "无法拉取 ${SOURCE_TAG}。请确认网络正常，然后重试。"
fi
ACTUAL_COMMIT="$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)"
[ "$ACTUAL_COMMIT" = "$SOURCE_COMMIT" ] || die "源码提交与安装脚本固定的版本不一致，已停止。"
[ -f "${SRC}/rabbit-mask/build.sh" ] || die "源码中缺少构建脚本，已停止。"

say "在本机构建（不使用固定签名证书，不安装新证书）"
(
  cd "${SRC}/rabbit-mask"
  ./build.sh --adhoc
)
BUILT_APP="${SRC}/rabbit-mask/dist/${APP_NAME}"
[ -d "$BUILT_APP" ] || die "构建完成但找不到应用包。"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${BUILT_APP}/Contents/Info.plist" 2>/dev/null || true)"
[ "$BUNDLE_ID" = "local.rabbitmask" ] || die "构建出的应用标识不符合预期，已停止。"
APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${BUILT_APP}/Contents/Info.plist" 2>/dev/null || true)"
[ -n "$APP_VERSION" ] || die "无法读取构建版本，已停止。"
/usr/bin/codesign --verify --deep --strict "$BUILT_APP" >/dev/null 2>&1 \
  || die "构建出的应用没有通过本机签名完整性校验。"

# Re-check immediately before staging, and never replace an existing app.
[ ! -e "$DEST" ] || die "安装目标已经出现：${DEST}。不会覆盖它。"
STAGE_PARENT="$(mktemp -d "${INSTALL_ROOT}/.RabbitMask-AI-Install.XXXXXX")" \
  || die "无法在 ${INSTALL_ROOT} 中创建临时目录。"
STAGED_APP="${STAGE_PARENT}/${APP_NAME}"
/usr/bin/ditto "$BUILT_APP" "$STAGED_APP"
/usr/bin/codesign --verify --deep --strict "$STAGED_APP" >/dev/null 2>&1 \
  || die "暂存的应用未通过签名校验，已停止。"

[ ! -e "$DEST" ] || die "安装目标在准备期间出现：${DEST}。不会覆盖它。"
/bin/mv -n "$STAGED_APP" "$DEST"
[ -d "$DEST" ] && [ ! -e "$STAGED_APP" ] || die "安装目标在写入期间出现，未覆盖已有应用。"
/usr/bin/codesign --verify --deep --strict "$DEST" >/dev/null 2>&1 \
  || die "安装后的应用未通过签名校验，请检查 ${DEST}。"

say "安装完成：${DEST}（版本 ${APP_VERSION}）"
say "自动更新未启用；这是本机源码安装通道。"
cat <<'EOF'

接下来需要你亲自完成：

1. 打开“应用程序”里的“兔子遮罩”。
2. 在设置窗口请求辅助功能权限；到“系统设置 → 隐私与安全性 → 辅助功能”打开“兔子遮罩”。
   如果系统还列出了“输入监控”，也请打开它。授权后退出并重新打开应用。
3. 在设置窗口设置一个 4 位数字 PIN 并保存。
4. 关闭设置窗口，重新打开应用，或从菜单栏兔子图标选择“立即遮挡”。
5. 遮挡后如 Touch ID 可用：按空格，再轻触 Touch ID。也可以直接输入 4 位 PIN。

这个安装通道不会自动更新，也不会自动覆盖已有应用。
它不能替代 macOS 原生锁屏；真正敏感的数据或长时间离座，请使用系统锁屏。
EOF
