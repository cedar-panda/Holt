#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

echo "▶ 正在以真 Release AOT 引擎編譯 iOS（並開啟 Holt 全套內建診斷功能）..."
flutter build ios --release --no-codesign \
  --dart-define=HOLT_ENABLE_DEVELOPER_DIAGNOSTICS=true \
  --dart-define=CACHE_DEBUG_ECHO=true

APP="build/ios/iphoneos/Runner.app"
PLIST="$APP/Frameworks/Flutter.framework/Info.plist"

if [ ! -f "$PLIST" ]; then
  echo "❌ 找不到 $PLIST，編譯未成功產出 Runner.app"
  exit 1
fi

MODE=$(/usr/libexec/PlistBuddy -c 'Print :BuildMode' "$PLIST")
echo "▶ 偵測到 Flutter.framework BuildMode = $MODE"

if [ "$MODE" != "release" ]; then
  echo "❌ 錯誤：引擎 BuildMode 為 $MODE（非 release），7 天簽裝上必黑屏，已中止打包！"
  exit 1
fi

if [ -f "$APP/Frameworks/App.framework/flutter_assets/kernel_blob.bin" ]; then
  echo "❌ 錯誤：偵測到殘留 Debug kernel_blob.bin，已中止打包！"
  exit 1
fi

OUT="$(pwd)/Holt-Standalone-Diagnostics.ipa"
TMP_DIR="$(mktemp -d /tmp/holt-release-diag-ipa.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$TMP_DIR/Payload"
ditto "$APP" "$TMP_DIR/Payload/Runner.app"
rm -f "$OUT"
(cd "$TMP_DIR" && ditto -c -k --sequesterRsrc --keepParent Payload "$OUT")

echo "✅ 打包完成（100% 真 Release 引擎 + 內建診斷全開，7 天一簽可直接桌面啟動）："
echo "   $OUT"
