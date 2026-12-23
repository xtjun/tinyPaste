#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="TinyPaste"
CONFIG="${CONFIG:-release}"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
APP="dist/${APP_NAME}.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
chmod +x "$APP/Contents/MacOS/$APP_NAME"
# 用稳定的 designated requirement（只绑定 bundle id）代替 ad-hoc 默认的 cdhash，
# 这样重新构建后辅助功能等 TCC 授权不会因为二进制哈希变化而失效。
codesign --force --sign - --timestamp=none \
  --requirements '=designated => identifier "local.tinypaste"' "$APP" >/dev/null
echo "已生成 $APP"
