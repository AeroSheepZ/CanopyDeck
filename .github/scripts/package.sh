#!/usr/bin/env bash
set -euo pipefail

# CanopyDeck 统一打包脚本（CI 与本机共用同一份实现）
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "${PROJECT_DIR}"

APP_NAME="CanopyDeck"
BUNDLE_ID="com.canopydeck.app"
REPO_SLUG="AeroSheepZ/CanopyDeck"
SPARKLE_PUBLIC_KEY="vJPcfIQuZ0bBnajTLE7uRgJWi4IkyGFTIVktMZXpFOM="
SPARKLE_FEED_URL="https://github.com/${REPO_SLUG}/releases/latest/download/appcast.xml"
MIN_MACOS="14.0"

# 若 xcrun 默认 SDK 不可用（例如指向缺失或损坏的 CommandLineTools SDK），回退至 Xcode 内 MacOSX.sdk。
if [[ -z "${SDKROOT:-}" ]]; then
    if ! xcrun --show-sdk-version >/dev/null 2>&1; then
        XCODE_SDK="$(xcode-select -p)/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
        if [[ -d "${XCODE_SDK}" ]]; then
            export SDKROOT="${XCODE_SDK}"
        fi
    fi
fi

# 版本号与构建号推导：
# - 传入 RELEASE_TAG=vX.Y.Z 且工作区干净时生成正式发布包（不写 CanopyDeckSourceRevision）
# - 其余情况为开发包，写入 git 修订并禁用自动更新
WORKTREE_STATUS="$(git status --porcelain 2>/dev/null || true)"
SOURCE_REVISION=""
if [[ -n "${RELEASE_TAG:-}" ]]; then
    if [[ ! "${RELEASE_TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "错误：RELEASE_TAG 必须符合 vX.Y.Z 格式，当前为 ${RELEASE_TAG}" >&2
        exit 1
    fi
    if [[ -n "${WORKTREE_STATUS}" ]]; then
        echo "错误：工作区不干净，不能打包正式发布版本" >&2
        exit 1
    fi
    APP_VERSION="${RELEASE_TAG#v}"
    echo "==> 0. 正式发布包：${APP_VERSION}"
else
    LATEST_TAG="$(git describe --tags --abbrev=0 2>/dev/null || echo "v0.0.0")"
    APP_VERSION="${LATEST_TAG#v}"
    SOURCE_REVISION="$(git describe --tags --always --dirty 2>/dev/null || echo "dev")"
    if [[ -n "${WORKTREE_STATUS}" && "${SOURCE_REVISION}" != *-dirty ]]; then
        SOURCE_REVISION="${SOURCE_REVISION}-dirty"
    fi
    echo "==> 0. 开发包：${APP_VERSION} (${SOURCE_REVISION})"
fi

APP_BUILD_VERSION="${APP_BUILD_VERSION:-$(git rev-list --count HEAD)}"
echo "==> 0.1 构建号：${APP_BUILD_VERSION}"

SOURCE_REVISION_PLIST=""
if [[ -n "${SOURCE_REVISION}" ]]; then
    SOURCE_REVISION_PLIST="    <key>CanopyDeckSourceRevision</key>
    <string>${SOURCE_REVISION}</string>"
fi

BUILD_DIR="${PROJECT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
FRAMEWORKS_DIR="${CONTENTS_DIR}/Frameworks"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> 1. 编译 Release 二进制..."
# 显式使用 swiftbuild 构建引擎，统一 CI（Swift 6.3.x）与本机（Swift 6.4+）的资源包结构及 Bundle.module 查找路径。
swift build -c release --build-system swiftbuild
BIN_DIR="$(swift build -c release --build-system swiftbuild --show-bin-path)"
BIN_PATH="${BIN_DIR}/${APP_NAME}"

SPARKLE_FRAMEWORK_SRC="${PROJECT_DIR}/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ ! -d "${SPARKLE_FRAMEWORK_SRC}" ]]; then
    echo "错误：未找到 Sparkle.framework（${SPARKLE_FRAMEWORK_SRC}）" >&2
    exit 1
fi

echo "==> 2. 组装 ${APP_NAME}.app..."
python3 -c 'import os, shutil, sys; p=sys.argv[1]; os.path.exists(p) and shutil.rmtree(p)' "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${FRAMEWORKS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"

# 显式拷贝当前目标的资源 bundle，避免增量构建目录里的历史废弃 bundle 混入。
RESOURCE_BUNDLES=(
    CanopyDeck_CanopyDeck.bundle
    CanopyDeck_CanopyDeckKit.bundle
    CanopyDeck_CanopyOpenInTerminal.bundle
    CanopyDeck_CanopyClipboard.bundle
    CanopyDeck_CanopyAirDrop.bundle
    CanopyDeck_CanopyPorts.bundle
    CanopyDeck_CanopyServices.bundle
    CanopyDeck_CanopyMCP.bundle
    CanopyDeck_canopy.bundle
)
for bundle_name in "${RESOURCE_BUNDLES[@]}"; do
    if [[ ! -d "${BIN_DIR}/${bundle_name}" ]]; then
        echo "错误：缺少资源包 ${bundle_name}（${BIN_DIR}/${bundle_name}）" >&2
        exit 1
    fi
    cp -R "${BIN_DIR}/${bundle_name}" "${RESOURCES_DIR}/${bundle_name}"
done

# 使用 ditto 拷贝 Sparkle.framework 以保留内部符号链接结构
ditto "${SPARKLE_FRAMEWORK_SRC}" "${FRAMEWORKS_DIR}/Sparkle.framework"

# 拷贝独立工具进程与控制面命令行工具，与主程序并排
TOOLS=(CanopyOpenInTerminal CanopyClipboard CanopyAirDrop CanopyPorts CanopyServices CanopyMCP canopy)
for tool in "${TOOLS[@]}"; do
    cp "${BIN_DIR}/${tool}" "${MACOS_DIR}/${tool}"
done

# 随应用内置仓库内薄 Skill，供设置窗「助手」页一键软链安装到各 Agent（逐级拒绝软链并显式限定 0644）
SKILL_SRC="${PROJECT_DIR}/skills/canopy/SKILL.md"
if [[ -L "${PROJECT_DIR}/skills" || -L "${PROJECT_DIR}/skills/canopy" || -L "${SKILL_SRC}" || ! -f "${SKILL_SRC}" ]]; then
    echo "错误：缺少或非普通内置 Skill 文件（${SKILL_SRC}）" >&2
    exit 1
fi
mkdir -p "${RESOURCES_DIR}/skills/canopy"
install -m 0644 "${SKILL_SRC}" "${RESOURCES_DIR}/skills/canopy/SKILL.md"

# 确保主程序包含 @executable_path/../Frameworks 搜索路径，以定位 Sparkle.framework
MAIN_BIN="${MACOS_DIR}/${APP_NAME}"
if ! otool -l "${MAIN_BIN}" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "${MAIN_BIN}"
fi

# 生成标准 AppIcon.icns
LOGO_SRC="${PROJECT_DIR}/Sources/CanopyDeck/Resources/AppLogo.jpg"
if [[ -f "${LOGO_SRC}" ]]; then
    ICONSET_DIR="$(mktemp -d)/CanopyDeck.iconset"
    mkdir -p "${ICONSET_DIR}"
    for size in 16 32 128 256 512; do
        sips -s format png -z "${size}" "${size}" "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_${size}x${size}.png" > /dev/null
        double=$((size * 2))
        sips -s format png -z "${double}" "${double}" "${LOGO_SRC}" --out "${ICONSET_DIR}/icon_${size}x${size}@2x.png" > /dev/null
    done
    iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"
    python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$(dirname "${ICONSET_DIR}")"
    cp "${LOGO_SRC}" "${RESOURCES_DIR}/AppLogo.jpg"
fi

# 主程序本地化占位目录（不得放入 MacOS/）
mkdir -p "${RESOURCES_DIR}/zh-Hans.lproj" "${RESOURCES_DIR}/en.lproj"
touch "${RESOURCES_DIR}/zh-Hans.lproj/.keep" "${RESOURCES_DIR}/en.lproj/.keep"

cat <<EOF > "${CONTENTS_DIR}/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD_VERSION}</string>
${SOURCE_REVISION_PLIST}
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh-Hans</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
        <string>en</string>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>SUFeedURL</key>
    <string>${SPARKLE_FEED_URL}</string>
    <key>SUPublicEDKey</key>
    <string>${SPARKLE_PUBLIC_KEY}</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>
    <key>SUScheduledCheckInterval</key>
    <integer>21600</integer>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
    <key>NSAppleEventsUsageDescription</key>
    <string>CanopyDeck 需要控制访达，以读取当前窗口中选中的文件或目录；没有选中项时读取窗口正在显示的目录。</string>
</dict>
</plist>
EOF

# 修正主程序 linked SDK 字段，使窗口控件按当前 SDK 样式渲染
LINKED_SDK="$(xcrun --show-sdk-version)"
MIN_OS="$(vtool -show-build "${MAIN_BIN}" | awk '/minos / { print $2; exit }')"
LD_VERSION="$(vtool -show-build "${MAIN_BIN}" | awk '/^[[:space:]]*version / { print $2; exit }')"
if [[ -z "${LINKED_SDK}" || -z "${MIN_OS}" ]]; then
    echo "错误：无法读取主程序构建版本" >&2
    exit 1
fi
STAMPED="$(mktemp)"
if [[ -n "${LD_VERSION}" ]]; then
    vtool -set-build-version macos "${MIN_OS}" "${LINKED_SDK}" -tool ld "${LD_VERSION}" -replace -output "${STAMPED}" "${MAIN_BIN}"
else
    vtool -set-build-version macos "${MIN_OS}" "${LINKED_SDK}" -replace -output "${STAMPED}" "${MAIN_BIN}"
fi
mv "${STAMPED}" "${MAIN_BIN}"

echo "==> 3. 由内向外签名（Sparkle 组件 -> 工具 -> 主程序）..."
SIGN_ARGS=(--force)
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    SELECTED_IDENTITY="${SIGN_IDENTITY}"
elif security find-identity -v -p codesigning | grep -q "Developer ID Application"; then
    SELECTED_IDENTITY="$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -n 1 | awk -F '"' '{print $2}')"
    SIGN_ARGS+=(--options runtime --timestamp)
elif security find-identity -v -p codesigning | grep -q "CanopyDeck Development"; then
    SELECTED_IDENTITY="CanopyDeck Development"
else
    SELECTED_IDENTITY="-"
fi
echo "==> 签名身份：${SELECTED_IDENTITY}"

# Developer ID 强制开启 Hardened Runtime 与时间戳
if [[ "${SELECTED_IDENTITY}" == "Developer ID Application"* && ! " ${SIGN_ARGS[*]} " =~ " --options " ]]; then
    SIGN_ARGS+=(--options runtime --timestamp)
fi

SPARKLE_DST="${FRAMEWORKS_DIR}/Sparkle.framework"
codesign "${SIGN_ARGS[@]}" --sign "${SELECTED_IDENTITY}" "${SPARKLE_DST}/Versions/B/XPCServices/Installer.xpc"
codesign "${SIGN_ARGS[@]}" --sign "${SELECTED_IDENTITY}" "${SPARKLE_DST}/Versions/B/XPCServices/Downloader.xpc"
codesign "${SIGN_ARGS[@]}" --sign "${SELECTED_IDENTITY}" "${SPARKLE_DST}/Versions/B/Autoupdate"
codesign "${SIGN_ARGS[@]}" --sign "${SELECTED_IDENTITY}" "${SPARKLE_DST}/Versions/B/Updater.app"
codesign "${SIGN_ARGS[@]}" --sign "${SELECTED_IDENTITY}" "${SPARKLE_DST}"

for tool in "${TOOLS[@]}"; do
    codesign "${SIGN_ARGS[@]}" --sign "${SELECTED_IDENTITY}" "${MACOS_DIR}/${tool}"
done
codesign "${SIGN_ARGS[@]}" --sign "${SELECTED_IDENTITY}" "${APP_BUNDLE}"

codesign --verify --deep --strict "${APP_BUNDLE}"
echo "==> 链接校验：$(otool -L "${MAIN_BIN}" | grep Sparkle | xargs)"

echo "==> 3.1 资源包与运行时路径硬性校验..."
for bundle_name in "${RESOURCE_BUNDLES[@]}"; do
    BUNDLE_PATH="${RESOURCES_DIR}/${bundle_name}"
    if [[ ! -f "${BUNDLE_PATH}/Contents/Info.plist" || \
          ! -f "${BUNDLE_PATH}/Contents/Resources/zh-Hans.lproj/Localizable.strings" || \
          ! -f "${BUNDLE_PATH}/Contents/Resources/en.lproj/Localizable.strings" ]]; then
        echo "错误：资源包 ${bundle_name} 结构异常或 Localizable.xcstrings 未编译（${BUNDLE_PATH}）" >&2
        exit 1
    fi
done
for bin_name in "${APP_NAME}" "${TOOLS[@]}"; do
    if strings "${MACOS_DIR}/${bin_name}" | grep -qE '/\.build/.*\.bundle'; then
        echo "错误：二进制 ${bin_name} 含硬编码 .build 资源包路径，移至用户机器会启动崩溃" >&2
        exit 1
    fi
done
"${MACOS_DIR}/canopy" --help > /dev/null

# 可选公证（仅当配置了 App Store Connect API Key 时执行）
NOTARIZED=0
if [[ -n "${APPLE_API_KEY_PATH:-}" && -n "${APPLE_API_KEY_ID:-}" && -n "${APPLE_API_ISSUER_ID:-}" ]]; then
    echo "==> 4. 提交 Apple 公证..."
    NOTARY_ZIP="$(mktemp -u).zip"
    ditto -c -k --keepParent "${APP_BUNDLE}" "${NOTARY_ZIP}"
    xcrun notarytool submit "${NOTARY_ZIP}" \
        --key "${APPLE_API_KEY_PATH}" \
        --key-id "${APPLE_API_KEY_ID}" \
        --issuer "${APPLE_API_ISSUER_ID}" \
        --wait
    rm -f "${NOTARY_ZIP}"
    xcrun stapler staple "${APP_BUNDLE}"
    NOTARIZED=1
fi

echo "==> 5. 生成标准发布产物（ZIP / 拖拽 DMG / SHA256SUMS.txt）..."
ZIP_PATH="${BUILD_DIR}/${APP_NAME}-macos.zip"
DMG_PATH="${BUILD_DIR}/${APP_NAME}.dmg"
SUMS_PATH="${BUILD_DIR}/SHA256SUMS.txt"
rm -f "${ZIP_PATH}" "${DMG_PATH}" "${SUMS_PATH}"

ditto -c -k --keepParent --norsrc --noextattr "${APP_BUNDLE}" "${ZIP_PATH}"

# 标准 macOS 拖拽安装 DMG：CanopyDeck.app + /Applications 替身，纯无头创建，兼容 CI 与本机。
DMG_STAGE="$(mktemp -d)"
ditto "${APP_BUNDLE}" "${DMG_STAGE}/${APP_NAME}.app"
ln -s /Applications "${DMG_STAGE}/Applications"
hdiutil create -volname "${APP_NAME}" -srcfolder "${DMG_STAGE}" -ov -format UDZO "${DMG_PATH}" > /dev/null
python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "${DMG_STAGE}"

if [[ "${NOTARIZED}" -eq 1 ]]; then
    xcrun notarytool submit "${DMG_PATH}" \
        --key "${APPLE_API_KEY_PATH}" \
        --key-id "${APPLE_API_KEY_ID}" \
        --issuer "${APPLE_API_ISSUER_ID}" \
        --wait
    xcrun stapler staple "${DMG_PATH}"
fi

(cd "${BUILD_DIR}" && shasum -a 256 "${APP_NAME}-macos.zip" "${APP_NAME}.dmg" > "$(basename "${SUMS_PATH}")")

if [[ "${KEEP_APP:-0}" != "1" ]]; then
    python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "${APP_BUNDLE}"
fi

echo "==> 完成："
echo "    zip:  ${ZIP_PATH}"
echo "    dmg:  ${DMG_PATH}"
echo "    sums: ${SUMS_PATH}"
