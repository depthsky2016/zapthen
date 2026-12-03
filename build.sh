#!/bin/bash
# 从源码构建 Zapthen.app，产物在 dist/Zapthen.app。
# Build Zapthen.app from source. Output: dist/Zapthen.app
#
# 需要：macOS 26 或更新、Xcode（含命令行工具）、XcodeGen（brew install xcodegen）。
#
# 可用的环境变量（都可以不设）：
#   CODESIGN_IDENTITY        签名身份；不设就用 ad-hoc 签名（-）
#   ZAPTHEN_BUNDLE_ID        Bundle ID，默认 dev.local.zapthen
#   ZAPTHEN_FEED_URL 和 ZAPTHEN_SU_PUBLIC_KEY
#                            两个都设了才启动 Sparkle 自动更新；默认不带自动更新
#   ZAPTHEN_TELEMETRY_HOST 和 ZAPTHEN_TELEMETRY_KEY
#                            匿名统计的接收地址与写入 key；两个都设了才发统计，默认不发
#   ZAPTHEN_PACK_CATALOG_URL 在线工具包目录地址（https，以 / 结尾）；默认不联网取目录
#   ZAPTHEN_EXTENSION_CATALOG_URL
#                            在线扩展清单地址（https）；默认只用随包内置清单
#
# 这个脚本不会安装到 /Applications、不会结束任何进程、不做公证、不上传任何东西。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "✗ 没有找到 XcodeGen。请先运行：brew install xcodegen"
  echo "✗ XcodeGen not found. Run: brew install xcodegen"
  exit 1
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "✗ 没有找到 xcodebuild，请先安装 Xcode。"
  exit 1
fi

SIGN_ID="${CODESIGN_IDENTITY:--}"
BUNDLE_ID="${ZAPTHEN_BUNDLE_ID:-dev.local.zapthen}"
OUT="$ROOT/dist"
DD="$ROOT/build/dd"

OVERRIDES=("ZAPTHEN_BUNDLE_ID=$BUNDLE_ID")
if [ -n "${ZAPTHEN_FEED_URL:-}" ] && [ -n "${ZAPTHEN_SU_PUBLIC_KEY:-}" ]; then
  OVERRIDES+=("ZAPTHEN_FEED_URL=$ZAPTHEN_FEED_URL" "ZAPTHEN_SU_PUBLIC_KEY=$ZAPTHEN_SU_PUBLIC_KEY")
  echo "  已写入 Sparkle 更新源"
else
  echo "  未同时设置 ZAPTHEN_FEED_URL / ZAPTHEN_SU_PUBLIC_KEY：不带自动更新"
fi
if [ -n "${ZAPTHEN_TELEMETRY_HOST:-}" ] && [ -n "${ZAPTHEN_TELEMETRY_KEY:-}" ]; then
  OVERRIDES+=("ZAPTHEN_TELEMETRY_HOST=$ZAPTHEN_TELEMETRY_HOST" "ZAPTHEN_TELEMETRY_KEY=$ZAPTHEN_TELEMETRY_KEY")
  echo "  已写入统计地址"
else
  echo "  未同时设置 ZAPTHEN_TELEMETRY_HOST / ZAPTHEN_TELEMETRY_KEY：不发送任何统计"
fi
[ -n "${ZAPTHEN_PACK_CATALOG_URL:-}" ] && OVERRIDES+=("ZAPTHEN_PACK_CATALOG_URL=$ZAPTHEN_PACK_CATALOG_URL")
[ -n "${ZAPTHEN_EXTENSION_CATALOG_URL:-}" ] && OVERRIDES+=("ZAPTHEN_EXTENSION_CATALOG_URL=$ZAPTHEN_EXTENSION_CATALOG_URL")

echo "▶ 1/4 生成 Xcode 工程"
xcodegen generate

echo "▶ 2/4 编译（Release，首次会拉取 Sparkle 源码，需要联网）"
xcodebuild -project NextStep.xcodeproj -scheme NextStep -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "$DD" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$SIGN_ID" DEVELOPMENT_TEAM="" \
  ENABLE_HARDENED_RUNTIME=NO CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO ENABLE_ON_DEMAND_RESOURCES=NO \
  "${OVERRIDES[@]}" build

APP_BUILT="$DD/Build/Products/Release/Zapthen.app"
[ -d "$APP_BUILT" ] || { echo "✗ 没有找到构建产物 $APP_BUILT"; exit 1; }

echo "▶ 3/4 拷出到 dist/"
rm -rf "$OUT/Zapthen.app"
mkdir -p "$OUT"
ditto "$APP_BUILT" "$OUT/Zapthen.app"
cp "$ROOT/THIRD-PARTY-NOTICES.md" "$OUT/Zapthen.app/Contents/Resources/THIRD-PARTY-NOTICES.md"
xattr -cr "$OUT/Zapthen.app"
# 补了一个资源文件，重新签一次（由内向外已由 xcodebuild 做过，这里只重签最外层）
codesign --force --sign "$SIGN_ID" "$OUT/Zapthen.app"

echo "▶ 4/4 校验签名"
codesign --verify --deep --strict "$OUT/Zapthen.app"
if [ "$SIGN_ID" = "-" ]; then
  echo "  已用 ad-hoc 签名。每次重新构建后，系统权限（辅助功能等）需要重新授权。"
fi

echo "✓ 完成：$OUT/Zapthen.app"
