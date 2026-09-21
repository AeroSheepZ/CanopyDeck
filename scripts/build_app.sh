#!/usr/bin/env bash
set -euo pipefail

# CanopyDeck 快速编译与打包脚本
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${PROJECT_DIR}"

APP_NAME="CanopyDeck"
# 版本号单一来源：CFBundleShortVersionString 须与 git 发布标签保持一致
APP_VERSION="0.2.0"
# 构建序号：CFBundleVersion，每次发版递增
APP_BUILD_VERSION="2"
BUILD_DIR="${PROJECT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> 1. 正在编译 Release 版本二进制..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="${BIN_DIR}/${APP_NAME}"

echo "==> 2. 组装 macOS .app 目录结构..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"

# 拷贝 SPM 生成的所有依赖资源 Bundles（供 Bundle.module 运行时定位）
if compgen -G "${BIN_DIR}/*.bundle" > /dev/null; then
    echo "==> 2.0 拷贝 SPM 资源 Bundle 到 Resources 目录..."
    cp -R "${BIN_DIR}"/*.bundle "${RESOURCES_DIR}/"
fi

LOGO_SRC="${PROJECT_DIR}/Sources/CanopyDeck/Resources/AppLogo.jpg"
if [[ -f "${LOGO_SRC}" ]]; then
    echo "==> 2.1 正在生成标准 macOS AppIcon.icns..."
    ICONSET_DIR="/tmp/CanopyDeck.iconset"
    rm -rf "${ICONSET_DIR}"
    mkdir -p "${ICONSET_DIR}"
    sips -s format png -z 16 16     "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_16x16.png" > /dev/null
    sips -s format png -z 32 32     "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_16x16@2x.png" > /dev/null
    sips -s format png -z 32 32     "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_32x32.png" > /dev/null
    sips -s format png -z 64 64     "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_32x32@2x.png" > /dev/null
    sips -s format png -z 128 128   "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_128x128.png" > /dev/null
    sips -s format png -z 256 256   "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_128x128@2x.png" > /dev/null
    sips -s format png -z 256 256   "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_256x256.png" > /dev/null
    sips -s format png -z 512 512   "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_256x256@2x.png" > /dev/null
    sips -s format png -z 512 512   "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_512x512.png" > /dev/null
    sips -s format png -z 1024 1024 "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_512x512@2x.png" > /dev/null
    iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"
    rm -rf "${ICONSET_DIR}"
    cp "${LOGO_SRC}" "${RESOURCES_DIR}/AppLogo.jpg"
fi

echo "==> 3. 生成 Info.plist..."
cat <<EOF > "${CONTENTS_DIR}/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>com.canopydeck.app</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD_VERSION}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "==> 4. 检测并执行代码签名..."
CERT_NAME="CanopyDeck Development"
SIGN_IDENTITY="-"

if security find-identity -v -p codesigning | grep -q "${CERT_NAME}"; then
    SIGN_IDENTITY="${CERT_NAME}"
    echo "==> 命中本地持久证书: \"${SIGN_IDENTITY}\"，TCC 权限将持久记忆。"
elif security find-identity -v -p codesigning | grep -q "Apple Development"; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | grep "Apple Development" | head -n 1 | awk -F '"' '{print $2}')"
    echo "==> 命中 Apple Development 证书: \"${SIGN_IDENTITY}\"。"
else
    echo "==> 未检测到有效持久代码签名证书，安全回落至 Ad-hoc 签名 (-)。"
    echo "    提示: 可在登录钥匙串创建 \"${CERT_NAME}\" 证书实现权限终身记忆。"
fi

codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"

echo "==> 5. 完成！CanopyDeck.app 已生成在: ${APP_BUNDLE}"
echo "==> 可运行以下命令启动: open \"${APP_BUNDLE}\""
