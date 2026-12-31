#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SDK="$(xcrun --show-sdk-path)"
CLANG="$(xcrun --find clang)"
mkdir -p "$ROOT/.build"

COMMON=(
  -fobjc-arc
  -mmacosx-version-min=14.0
  -arch arm64
  -isysroot "$SDK"
  -I "$ROOT/Sources"
  -Wall -Wextra -Wno-deprecated-declarations
)

"$CLANG" "${COMMON[@]}" \
  "$ROOT/Tests/PinStoreTest.m" \
  "$ROOT/Sources/RMPinStore.m" \
  -framework Foundation \
  -framework Security \
  -o "$ROOT/.build/pin_test"

"$ROOT/.build/pin_test"

"$CLANG" "${COMMON[@]}" \
  "$ROOT/Tests/BiometricCoordinatorTest.m" \
  "$ROOT/Sources/RMBiometricAuthenticator.m" \
  "$ROOT/Sources/RMBiometricUnlockCoordinator.m" \
  -framework Foundation \
  -framework LocalAuthentication \
  -o "$ROOT/.build/biometric_test"

"$ROOT/.build/biometric_test"

if [ "${1:-}" = "--cover" ]; then
  echo "即将运行遮罩冒烟测试：屏幕会短暂显示遮罩，自动测试一次错误 PIN 和一次正确 PIN 后退出。"
  "$CLANG" "${COMMON[@]}" \
    "$ROOT/Tests/CoverSmokeTest.m" \
    "$ROOT/Sources/RMAmbientBackgroundView.m" \
    "$ROOT/Sources/RMCoverController.m" \
    "$ROOT/Sources/RMPinStore.m" \
    -framework Cocoa \
    -framework QuartzCore \
    -framework Security \
    -o "$ROOT/.build/cover_smoke_test"
  "$ROOT/.build/cover_smoke_test"
fi
