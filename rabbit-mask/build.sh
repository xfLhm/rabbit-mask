#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/dist/兔子遮罩.app"
BUILD_DIR="$ROOT/.build"
SDK="$(xcrun --show-sdk-path)"
CLANG="$(xcrun --find clang)"

mkdir -p "$BUILD_DIR" "$APP/Contents/MacOS" "$APP/Contents/Resources"

CFLAGS=(-O2 -g)
if [ "${1:-}" = "--debug" ]; then
  CFLAGS=(-O0 -g -DRM_DEBUG=1)
fi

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

/usr/bin/codesign --force --sign - "$APP" >/dev/null
/usr/bin/codesign --verify --deep --strict "$APP"

echo "已构建：$APP"
