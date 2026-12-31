#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SDK="$(xcrun --show-sdk-path)"
CLANG="$(xcrun --find clang)"
mkdir -p "$ROOT/.build"
TEST_DIAGNOSTICS="$ROOT/.build/test-diagnostics"
mkdir -p "$TEST_DIAGNOSTICS"
export RABBITMASK_DIAGNOSTIC_DIRECTORY="$TEST_DIAGNOSTICS"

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
  "$ROOT/Tests/InputPolicyTest.m" \
  "$ROOT/Sources/RMInputPolicy.m" \
  -framework Foundation \
  -framework ApplicationServices \
  -o "$ROOT/.build/input_policy_test"

"$ROOT/.build/input_policy_test"

"$CLANG" "${COMMON[@]}" \
  "$ROOT/Tests/BiometricCoordinatorTest.m" \
  "$ROOT/Sources/RMBiometricAuthenticator.m" \
  "$ROOT/Sources/RMBiometricUnlockCoordinator.m" \
  "$ROOT/Sources/RMDiagnosticLog.m" \
  -framework Foundation \
  -framework LocalAuthentication \
  -o "$ROOT/.build/biometric_test"

"$ROOT/.build/biometric_test"

"$CLANG" "${COMMON[@]}" \
  "$ROOT/Tests/UpdateTest.m" \
  "$ROOT/Sources/RMUpdateManifest.m" \
  "$ROOT/Sources/RMUpdateVerifier.m" \
  "$ROOT/Sources/RMUpdateInstaller.m" \
  "$ROOT/Sources/RMUpdateController.m" \
  -framework Foundation \
  -framework Cocoa \
  -framework Security \
  -o "$ROOT/.build/update_test"

if [ -d "$ROOT/dist/兔子遮罩.app" ] && [ -f "$ROOT/signing/expected-requirement.txt" ]; then
  RABBITMASK_SIGNED_FIXTURE="$ROOT/dist/兔子遮罩.app" \
  RABBITMASK_EXPECTED_REQUIREMENT="$ROOT/signing/expected-requirement.txt" \
  "$ROOT/.build/update_test"
else
  "$ROOT/.build/update_test"
fi

if [ "${1:-}" = "--cover" ]; then
  echo "即将运行遮罩冒烟测试：屏幕会短暂显示遮罩，自动测试一次错误 PIN 和一次正确 PIN 后退出。"
  "$CLANG" "${COMMON[@]}" \
    "$ROOT/Tests/CoverSmokeTest.m" \
    "$ROOT/Sources/RMAmbientBackgroundView.m" \
    "$ROOT/Sources/RMCoverController.m" \
    "$ROOT/Sources/RMPinStore.m" \
    "$ROOT/Sources/RMDiagnosticLog.m" \
    -framework Cocoa \
    -framework QuartzCore \
    -framework ApplicationServices \
    -framework Security \
    -o "$ROOT/.build/cover_smoke_test"
  "$ROOT/.build/cover_smoke_test"
fi
