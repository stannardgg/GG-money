#!/bin/zsh
# 构建 BudgetPulse.app（无 Xcode 的纯 Command Line Tools 环境可用）
# 用法：./Scripts/build_app.sh [debug|release]
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="BudgetPulse"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
SRC_ICON="${ICON_SRC:-$ROOT/../flow_money_gold_coin_v1_1797399356382.jpg}"

echo "==> 1/4 编译 ($CONFIG)"
if [ "$CONFIG" = "release" ]; then
  swift build -c release --disable-sandbox
else
  swift build --disable-sandbox
fi

BIN=".build/$CONFIG/$APP_NAME"
RES_BUNDLE=".build/$CONFIG/${APP_NAME}_${APP_NAME}.bundle"
[ -x "$BIN" ] || { echo "找不到可执行文件 $BIN"; exit 1; }

echo "==> 2/4 准备图标"
mkdir -p "$ROOT/Build"
ICNS="$ROOT/Build/AppIcon.icns"
if [ ! -f "$ICNS" ] && [ -f "$SRC_ICON" ]; then
  ICONSET="$ROOT/Build/AppIcon.iconset"
  rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -s format png -z $s $s "$SRC_ICON" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s*2))
    sips -s format png -z $d $d "$SRC_ICON" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$ICNS"
fi

echo "==> 3/4 组装 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
if [ -d "$RES_BUNDLE" ]; then
  cp -R "$RES_BUNDLE" "$APP/Contents/Resources/"
fi
[ -f "$ICNS" ] && cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>BudgetPulse</string>
    <key>CFBundleDisplayName</key><string>BudgetPulse</string>
    <key>CFBundleExecutable</key><string>BudgetPulse</string>
    <key>CFBundleIdentifier</key><string>com.budgetpulse.app</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.finance</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSSupportsAutomaticTermination</key><false/>
    <key>NSSupportsSuddenTermination</key><false/>
    <key>NSHumanReadableCopyright</key><string>BudgetPulse · 本地优先的预算管理工具</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> 4/4 Ad-hoc 签名"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || echo "（签名跳过）"

echo "完成：$APP"
