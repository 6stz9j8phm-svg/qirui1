#!/usr/bin/env bash
# 在 macOS 上一键出 ipa（未签名 / 或用你的证书签名）
set -euo pipefail
cd "$(dirname "$0")"

command -v xcodegen >/dev/null 2>&1 || { echo "先安装：brew install xcodegen"; exit 1; }
xcodegen generate

rm -rf build
xcodebuild -project HajiruiIOS.xcodeproj \
  -scheme HajiruiIOS \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  archive -archivePath build/HajiruiIOS.xcarchive

APP="build/HajiruiIOS.xcarchive/Products/Applications/HajiruiIOS.app"
[ -d "$APP" ] || { echo "没有产出 .app"; exit 1; }

mkdir -p build/Payload
cp -R "$APP" build/Payload/
(cd build && zip -qry HajiruiIOS-unsigned.ipa Payload)
echo "产出：$(pwd)/build/HajiruiIOS-unsigned.ipa"
echo "装到 iPhone：用 Sideloadly / AltStore / TrollStore 签名安装，或用你自己的开发者证书重签。"
