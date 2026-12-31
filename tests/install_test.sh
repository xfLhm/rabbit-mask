#!/bin/bash
# Isolated tests for the AI source-install entrypoint.
# Every successful test installs into a temporary directory, never /Applications.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALLER="$ROOT/install.sh"
SOURCE_REPO_FOR_TEST="${RABBITMASK_TEST_SOURCE_REPO:-https://github.com/xfLhm/rabbit-mask.git}"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/rabbitmask-ai-install-tests.XXXXXX")"
LAST_LOG=""
PASS=0
FAIL=0

cleanup() {
  chmod -R u+w "$TEST_ROOT" 2>/dev/null || true
  rm -rf "$TEST_ROOT"
}
trap cleanup EXIT

pass() {
  PASS=$((PASS + 1))
  printf 'PASS  %s\n' "$1"
}

fail() {
  FAIL=$((FAIL + 1))
  printf 'FAIL  %s\n' "$1"
}

contains() {
  grep -Fq -- "$2" "$1"
}

run_installer() {
  local label="$1"
  shift
  LAST_LOG="${TEST_ROOT}/${label}.log"
  env RABBITMASK_TEST_MODE=1 "$@" "$INSTALLER" >"$LAST_LOG" 2>&1
}

make_stub() {
  local path="$1"
  local body="$2"
  printf '%s\n' "$body" >"$path"
  chmod +x "$path"
}

STUB_NOT_RUNNING="${TEST_ROOT}/bin-not-running"
STUB_RUNNING="${TEST_ROOT}/bin-running"
STUB_ARCH="${TEST_ROOT}/bin-arch"
STUB_NO_CLT="${TEST_ROOT}/bin-no-clt"
mkdir -p "$STUB_NOT_RUNNING" "$STUB_RUNNING" "$STUB_ARCH" "$STUB_NO_CLT"

make_stub "${STUB_NOT_RUNNING}/pgrep" '#!/bin/sh
exit 1'
make_stub "${STUB_RUNNING}/pgrep" '#!/bin/sh
exit 0'
make_stub "${STUB_ARCH}/uname" '#!/bin/sh
case "${1:-}" in
  -s) echo Darwin ;;
  -m) echo x86_64 ;;
  *) /usr/bin/uname "$@" ;;
esac'
make_stub "${STUB_NO_CLT}/xcrun" '#!/bin/sh
exit 1'

# 1. Refuse to touch an existing app.
GUARD_ROOT="${TEST_ROOT}/guard/Applications"
mkdir -p "${GUARD_ROOT}/兔子遮罩.app"
printf 'marker\n' >"${GUARD_ROOT}/兔子遮罩.app/marker"
if run_installer already-installed \
  RABBITMASK_TEST_INSTALL_ROOT="$GUARD_ROOT" \
  RABBITMASK_TEST_SOURCE_REPO="$TEST_ROOT/no-such-repo" \
  PATH="${STUB_NOT_RUNNING}:${PATH}"; then
  fail "existing app must stop installation"
elif contains "$LAST_LOG" "已经安装" && [ -f "${GUARD_ROOT}/兔子遮罩.app/marker" ]; then
  pass "existing app is left untouched"
else
  fail "existing app guard did not explain or preserve the target"
  cat "$LAST_LOG"
fi

# 2. Refuse an unsupported architecture.
ARCH_ROOT="${TEST_ROOT}/arch/Applications"
mkdir -p "$ARCH_ROOT"
if run_installer unsupported-arch \
  RABBITMASK_TEST_INSTALL_ROOT="$ARCH_ROOT" \
  RABBITMASK_TEST_SOURCE_REPO="$TEST_ROOT/no-such-repo" \
  PATH="${STUB_ARCH}:${STUB_NOT_RUNNING}:${PATH}"; then
  fail "unsupported architecture must stop installation"
elif contains "$LAST_LOG" "Apple 芯片" && [ ! -e "${ARCH_ROOT}/兔子遮罩.app" ]; then
  pass "Intel Mac is rejected before download"
else
  fail "architecture guard failed"
  cat "$LAST_LOG"
fi

# 3. Refuse missing Command Line Tools.
CLT_ROOT="${TEST_ROOT}/clt/Applications"
mkdir -p "$CLT_ROOT"
if run_installer missing-clt \
  RABBITMASK_TEST_INSTALL_ROOT="$CLT_ROOT" \
  RABBITMASK_TEST_SOURCE_REPO="$TEST_ROOT/no-such-repo" \
  PATH="${STUB_NO_CLT}:${STUB_NOT_RUNNING}:${PATH}"; then
  fail "missing Command Line Tools must stop installation"
elif contains "$LAST_LOG" "Command Line Tools" && [ ! -e "${CLT_ROOT}/兔子遮罩.app" ]; then
  pass "missing Command Line Tools is rejected"
else
  fail "Command Line Tools guard failed"
  cat "$LAST_LOG"
fi

# 4. Refuse while RabbitMask is running.
RUNNING_ROOT="${TEST_ROOT}/running/Applications"
mkdir -p "$RUNNING_ROOT"
if run_installer app-running \
  RABBITMASK_TEST_INSTALL_ROOT="$RUNNING_ROOT" \
  RABBITMASK_TEST_SOURCE_REPO="$TEST_ROOT/no-such-repo" \
  PATH="${STUB_RUNNING}:${PATH}"; then
  fail "running app must stop installation"
elif contains "$LAST_LOG" "正在运行" && [ ! -e "${RUNNING_ROOT}/兔子遮罩.app" ]; then
  pass "running app is detected"
else
  fail "running-process guard failed"
  cat "$LAST_LOG"
fi

# 5. Refuse a read-only install directory. Skip only when running as root.
if [ "$(id -u)" -ne 0 ]; then
  ROOT_READONLY="${TEST_ROOT}/readonly/Applications"
  mkdir -p "$ROOT_READONLY"
  chmod 500 "$ROOT_READONLY"
  if run_installer read-only \
    RABBITMASK_TEST_INSTALL_ROOT="$ROOT_READONLY" \
    RABBITMASK_TEST_SOURCE_REPO="$TEST_ROOT/no-such-repo" \
    PATH="${STUB_NOT_RUNNING}:${PATH}"; then
    fail "read-only install directory must stop installation"
  elif contains "$LAST_LOG" "不能写入" && [ ! -e "${ROOT_READONLY}/兔子遮罩.app" ]; then
    pass "read-only install directory is rejected without sudo"
  else
    fail "read-only directory guard failed"
    cat "$LAST_LOG"
  fi
  chmod 700 "$ROOT_READONLY"
else
  printf 'SKIP  read-only directory guard (running as root)\n'
fi

# 6. A tag whose commit differs from the pin is never built.
MISMATCH_ROOT="${TEST_ROOT}/mismatch/Applications"
mkdir -p "$MISMATCH_ROOT"
if run_installer commit-mismatch \
  RABBITMASK_TEST_INSTALL_ROOT="$MISMATCH_ROOT" \
  RABBITMASK_TEST_SOURCE_REPO="$SOURCE_REPO_FOR_TEST" \
  RABBITMASK_TEST_SOURCE_COMMIT="0000000000000000000000000000000000000000" \
  PATH="${STUB_NOT_RUNNING}:${PATH}"; then
  fail "commit mismatch must stop installation"
elif contains "$LAST_LOG" "不一致" && [ ! -e "${MISMATCH_ROOT}/兔子遮罩.app" ]; then
  pass "source commit mismatch is rejected before build"
else
  fail "commit guard failed"
  cat "$LAST_LOG"
fi

# 7. A missing tag stops before building.
MISSING_TAG_ROOT="${TEST_ROOT}/missing-tag/Applications"
mkdir -p "$MISSING_TAG_ROOT"
if run_installer missing-tag \
  RABBITMASK_TEST_INSTALL_ROOT="$MISSING_TAG_ROOT" \
  RABBITMASK_TEST_SOURCE_REPO="$SOURCE_REPO_FOR_TEST" \
  RABBITMASK_TEST_SOURCE_TAG="v0.0.0-does-not-exist" \
  PATH="${STUB_NOT_RUNNING}:${PATH}"; then
  fail "missing tag must stop installation"
elif contains "$LAST_LOG" "无法拉取" && [ ! -e "${MISSING_TAG_ROOT}/兔子遮罩.app" ]; then
  pass "missing release tag is rejected"
else
  fail "missing-tag guard failed"
  cat "$LAST_LOG"
fi

# 8. The full path builds, signs locally and installs only in the temp root.
SUCCESS_ROOT="${TEST_ROOT}/success/Applications"
mkdir -p "$SUCCESS_ROOT"
if ! run_installer success \
  RABBITMASK_TEST_INSTALL_ROOT="$SUCCESS_ROOT" \
  RABBITMASK_TEST_SOURCE_REPO="$SOURCE_REPO_FOR_TEST" \
  PATH="${STUB_NOT_RUNNING}:${PATH}"; then
  fail "isolated source installation should succeed"
  cat "$LAST_LOG"
else
  INSTALLED="${SUCCESS_ROOT}/兔子遮罩.app"
  if [ -d "$INSTALLED" ] \
    && /usr/bin/codesign --verify --deep --strict "$INSTALLED" >/dev/null 2>&1 \
    && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${INSTALLED}/Contents/Info.plist")" = "local.rabbitmask" ] \
    && contains "$LAST_LOG" "安装完成"; then
    pass "source builds, verifies and installs into the test root"
  else
    fail "success path did not produce a verified app"
    cat "$LAST_LOG"
  fi
  if find "$SUCCESS_ROOT" -maxdepth 1 -name '.RabbitMask-AI-Install.*' -print -quit | grep -q .; then
    fail "temporary staging directory was left behind"
  else
    pass "temporary staging directory is cleaned up"
  fi
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
