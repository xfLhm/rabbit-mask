#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/dist/兔子遮罩.app"
BUILD_DIR="$ROOT/.build"
SDK="$(xcrun --show-sdk-path)"
CLANG="$(xcrun --find clang)"
SIGNING_IDENTITY="RabbitMask Local Signing"
ADHOC=0

mkdir -p "$BUILD_DIR" "$APP/Contents/MacOS" "$APP/Contents/Resources"

CFLAGS=(-O2 -g)
for argument in "$@"; do
  case "$argument" in
    --debug) CFLAGS=(-O0 -g -DRM_DEBUG=1) ;;
    --adhoc) ADHOC=1 ;;
    *) echo "用法：$0 [--debug] [--adhoc]" >&2; exit 2 ;;
  esac
done

"$CLANG" \
  -fobjc-arc \
  -mmacosx-version-min=14.0 \
  -arch arm64 \
  -isysroot "$SDK" \
  -I "$ROOT/Sources" \
  -Wall -Wextra -Wno-deprecated-declarations \
  "${CFLAGS[@]}" \
  "$ROOT"/Sources/*.m \
  -framework Cocoa \
  -framework QuartzCore \
  -framework ApplicationServices \
  -framework IOKit \
  -framework LocalAuthentication \
  -framework Security \
  -o "$BUILD_DIR/RabbitMask"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Resources/RabbitMark.png" "$APP/Contents/Resources/RabbitMark.png"
cp "$BUILD_DIR/RabbitMask" "$APP/Contents/MacOS/RabbitMask"
chmod 755 "$APP/Contents/MacOS/RabbitMask"

if [ "$ADHOC" -eq 1 ]; then
  /usr/bin/codesign --force --sign - "$APP" >/dev/null
  /usr/bin/codesign --verify --deep --strict "$APP"
  echo "警告：这是仅用于开发的 ad-hoc 构建，不能发布为自动更新。" >&2
else
  "$ROOT/scripts/setup_signing.sh" --check >/dev/null
  rm -rf "$APP/_CodeSignature"
  /usr/bin/codesign --force --sign "$SIGNING_IDENTITY" --timestamp=none "$APP" >/dev/null
  /usr/bin/codesign --verify --deep --strict "$APP"
  REQUIREMENT_FILE="$ROOT/signing/expected-requirement.txt"
  if [ -f "$REQUIREMENT_FILE" ]; then
    EXPECTED_REQUIREMENT="$(cat "$REQUIREMENT_FILE")"
    /usr/bin/codesign --verify --deep --strict -R="$EXPECTED_REQUIREMENT" "$APP" >/dev/null
  fi
fi

printf '已构建：%s（版本 %s，build %s）\n' \
  "$APP" \
  "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")" \
  "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
