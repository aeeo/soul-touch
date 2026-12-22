#!/usr/bin/env bash
# 组装 ad-hoc 预览包：dist/SoulTouch-<版本>.zip、.dmg 与 SHA256SUMS。
#
# SoulTouch 的触控板 shim 只描述 arm64 的 MTTouch 内存布局，本次只发 arm64。
# 带 Developer ID 公证的分发构建走 scripts/build.mjs --distribution。
#
# 环境变量：
#   EXPECTED_VERSION=  与 package.json 不一致时失败（tag 校验用）

set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(node -p "require('./package.json').version")"
PLIST_VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
if [ "$VERSION" != "$PLIST_VERSION" ]; then
  echo "error: package.json ${VERSION} 与 Info.plist ${PLIST_VERSION} 版本不一致" >&2
  exit 1
fi
if [ -n "${EXPECTED_VERSION:-}" ] && [ "$EXPECTED_VERSION" != "$VERSION" ]; then
  echo "error: tag 版本 ${EXPECTED_VERSION} 与 package.json ${VERSION} 不一致" >&2
  exit 1
fi

npm run build

APP="build/SoulTouch.app"
BIN="$APP/Contents/MacOS/SoulTouch"
if [ ! -x "$BIN" ]; then
  echo "error: $BIN 不存在" >&2
  exit 1
fi
ARCHS="$(lipo -archs "$BIN")"
case " $ARCHS " in *" arm64 "*) ;; *) echo "error: 产物缺 arm64：$ARCHS" >&2; exit 1 ;; esac
codesign --verify --strict --verbose=2 "$APP"
test "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" = "$VERSION" \
  || { echo "error: 包内 Info.plist 版本与 package.json 不一致" >&2; exit 1; }

rm -rf dist
mkdir -p dist
ditto -c -k --sequesterRsrc --keepParent "$APP" "dist/SoulTouch-${VERSION}.zip"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/SoulTouch.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create \
  -volname "SoulTouch" \
  -srcfolder "$STAGE" \
  -ov -format UDZO \
  "dist/SoulTouch-${VERSION}.dmg" >/dev/null

(
  cd dist
  shasum -a 256 ./*.zip ./*.dmg > SHA256SUMS
)

echo "packaged ${VERSION}（${ARCHS}）"
ls -lh dist
echo "note: ad-hoc 签名，未公证；首次打开需在系统设置里放行一次。"
