#!/usr/bin/env bash
set -euo pipefail

# CanopyDeck 快速编译与打包脚本
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${PROJECT_DIR}"

APP_NAME="CanopyDeck"
# 营销版本与构建号。何时修改见 AGENTS.md 4.3。
APP_VERSION="0.21.0"
APP_BUILD_VERSION="58"

# 版本一致性闸门
# 若当前 HEAD 恰好打有标签，其版本号必须与 APP_VERSION 一致，杜绝「git 标签版本 != .app
# 自述版本」的漂移。HEAD 未打标签时静默跳过——本地开发构建不应被此闸门打断。
# 兼容 v 前缀（v0.2.0 与 0.2.0 视为同一版本）。
GIT_TAG="$(git describe --exact-match --tags HEAD 2>/dev/null || true)"
TAG_VERSION="${GIT_TAG#v}"
if [[ -n "${GIT_TAG}" ]]; then
    if [[ "${TAG_VERSION}" != "${APP_VERSION}" ]]; then
        echo "错误：HEAD 标签版本 ${TAG_VERSION} 与脚本 APP_VERSION ${APP_VERSION} 不一致" >&2
        echo "      请同步 scripts/build_app.sh 顶部的 APP_VERSION 后再打包" >&2
        exit 1
    fi
    echo "==> 0. 版本一致性校验通过：git 标签 ${GIT_TAG} == APP_VERSION ${APP_VERSION}"
fi

# 发布包：HEAD 恰好是与 APP_VERSION 一致的标签，且工作区干净（含未跟踪文件）。
# 其余本地包写入 CanopyDeckSourceRevision。关于区据此附上 dev，托盘标题仍只显示营销版本。
WORKTREE_STATUS="$(git status --porcelain 2>/dev/null || true)"
SOURCE_REVISION=""
if [[ -n "${GIT_TAG}" && "${TAG_VERSION}" == "${APP_VERSION}" && -z "${WORKTREE_STATUS}" ]]; then
    echo "==> 0.1 发布包：${APP_VERSION} (${APP_BUILD_VERSION})"
else
    SOURCE_REVISION="$(git describe --tags --always --dirty 2>/dev/null || true)"
    if [[ -z "${SOURCE_REVISION}" ]]; then
        SOURCE_REVISION="dev"
    elif [[ -n "${WORKTREE_STATUS}" && "${SOURCE_REVISION}" != *-dirty ]]; then
        SOURCE_REVISION="${SOURCE_REVISION}-dirty"
    fi
    echo "==> 0.1 开发包：${APP_VERSION} (${APP_BUILD_VERSION}) ${SOURCE_REVISION}"
fi
SOURCE_REVISION_PLIST=""
if [[ -n "${SOURCE_REVISION}" ]]; then
    SOURCE_REVISION_PLIST="    <key>CanopyDeckSourceRevision</key>
    <string>${SOURCE_REVISION}</string>"
fi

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
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <!-- 工具页面在本机回环地址上，网页视图需要能加载这一段。 -->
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

echo "==> 3.05 写入 Resources 下空本地化目录，主程序能解析 zh-Hans / en。"
# 不得放进 MacOS：空 .lproj 会被 codesign 当成非法子 bundle。
# 工具进程走各自 Bundle.module 资源包 + CANOPY_APPLE_LANGUAGES，不依赖 MacOS/*.lproj。
mkdir -p "${RESOURCES_DIR}/zh-Hans.lproj" "${RESOURCES_DIR}/en.lproj"
touch "${RESOURCES_DIR}/zh-Hans.lproj/.keep" "${RESOURCES_DIR}/en.lproj/.keep"

echo "==> 3.1 拷贝工具进程到 MacOS 目录，与主程序并排。"
for tool in CanopySysPulse CanopyOpenInTerminal CanopyClipboard CanopyAirDrop CanopyMCP; do
    cp "${BIN_DIR}/${tool}" "${MACOS_DIR}/${tool}"
done
# SwiftPM 把 sdk 字段写成部署目标。系统用这个字段决定窗口按钮走当前样式还是旧样式。
# 最低系统保持二进制里的 minos，只把 sdk 改成这次编译实际用的 SDK。
echo "==> 3.2 把主程序的链接 SDK 记成当前 SDK，窗口按钮才用系统当前样式。"
LINKED_SDK="$(xcrun --show-sdk-version)"
MAIN_BIN="${MACOS_DIR}/${APP_NAME}"
MIN_OS="$(vtool -show-build "${MAIN_BIN}" | awk '/minos / { print $2; exit }')"
LD_VERSION="$(vtool -show-build "${MAIN_BIN}" | awk '/^[[:space:]]*version / { print $2; exit }')"
if [[ -z "${LINKED_SDK}" || -z "${MIN_OS}" ]]; then
    echo "无法读取主程序的构建版本" >&2
    exit 1
fi
STAMPED="$(mktemp)"
if [[ -n "${LD_VERSION}" ]]; then
    vtool -set-build-version macos "${MIN_OS}" "${LINKED_SDK}" -tool ld "${LD_VERSION}" -replace -output "${STAMPED}" "${MAIN_BIN}"
else
    vtool -set-build-version macos "${MIN_OS}" "${LINKED_SDK}" -replace -output "${STAMPED}" "${MAIN_BIN}"
fi
mv "${STAMPED}" "${MAIN_BIN}"
echo "==> 链接 SDK ${LINKED_SDK}，最低系统 ${MIN_OS}"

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

# 访达窗口里只有应用。左边写双击安装，箭头指向应用。打开并确认后才会装进应用程序，并收走映像和安装包。
# 窗口数字是含标题栏的外框。底图和图标位置用扣掉标题栏后的内容区，像素和点一一对应。
layout_disk_image() {
    local app_bundle="$1"
    local dmg_path="$2"
    local window_x=240
    local window_y=160
    local window_width=560
    local window_height=360
    # 隐藏工具栏和状态栏后，访达标题栏仍占的高度。
    local titlebar_height=32
    local content_width="${window_width}"
    local content_height=$((window_height - titlebar_height))
    local icon_size=128
    # 图标中心。上下留给图标名称，左右留给说明和箭头，都落在内容区里。
    local app_x=448
    local app_y=140
    # 底图没铺满时的垫色。与底图 BACKGROUND（纯黑）同一色；AppleScript 色分量 0…65535。
    local background_color=0
    local work
    work="$(mktemp -d)"
    local mount="/Volumes/CanopyDeck"
    local rw="${work}/rw.sparsebundle"
    local background="${work}/background.png"
    local renderer
    renderer="$(mktemp)"
    local mounted=0

    cleanup_layout() {
        if [[ "${mounted}" -eq 1 ]]; then
            diskutil eject "${mount}" >/dev/null 2>&1 || true
        fi
        rm -rf "${work}" "${renderer}"
    }
    trap cleanup_layout RETURN

    swiftc "${PROJECT_DIR}/scripts/RenderDiskImageBackground.swift" -o "${renderer}"
    "${renderer}" "${background}" \
        "${content_width}" "${content_height}" \
        "${app_x}" "${app_y}" "${icon_size}"

    if [[ -d /Volumes/CanopyDeck ]]; then
        diskutil eject /Volumes/CanopyDeck >/dev/null 2>&1 || true
    fi

    diskutil image create blank --format UDSB --size 128m --volumeName "CanopyDeck" --fs APFS "${rw}"
    # --nobrowse：挂上时访达不自己打开窗口。布置仍要开一次，窗口放在最终位置。
    diskutil image attach --nobrowse --mountPoint "${mount}" "${rw}" >/dev/null
    if [[ ! -d "${mount}" ]]; then
        echo "磁盘映像没有挂到 ${mount}" >&2
        exit 1
    fi
    mounted=1

    ditto "${app_bundle}" "${mount}/CanopyDeck.app"
    mkdir -p "${mount}/.background"
    cp "${background}" "${mount}/.background/background.png"
    chflags hidden "${mount}/.background"

    # 访达会把屏幕外的窗口拉回桌面，不能靠挪出屏幕来藏。窗口从头到尾用最终位置。
    # 图标位置会把窗口尺寸打回默认值，所以外框要再写一遍，再等访达记下底图和图标。
    local visible_bounds="{${window_x}, ${window_y}, $((window_x + window_width)), $((window_y + window_height))}"

    osascript <<EOF
tell application "Finder"
    open POSIX file "${mount}"
    tell disk "CanopyDeck"
        set the bounds of container window to ${visible_bounds}
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to ${icon_size}
        set background color of viewOptions to {${background_color}, ${background_color}, ${background_color}}
        set background picture of viewOptions to file ".background:background.png"
        set position of item "CanopyDeck.app" of container window to {${app_x}, ${app_y}}
        set the bounds of container window to ${visible_bounds}
        update without registering applications
        delay 1
        close
    end tell
end tell
EOF

    sync
    diskutil eject "${mount}"
    mounted=0
    # 按文件重打包会换掉卷标识，访达里的底图别名就失效。转换保留原来的卷。
    hdiutil convert "${rw}" -format UDZO -imagekey zlib-level=9 -o "${dmg_path}" >/dev/null
}

echo "==> 5. 打包 zip 与 DMG..."
ZIP_PATH="${BUILD_DIR}/CanopyDeck-macos.zip"
DMG_PATH="${BUILD_DIR}/CanopyDeck.dmg"
rm -f "${ZIP_PATH}" "${DMG_PATH}"
ditto -c -k --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"
layout_disk_image "${APP_BUNDLE}" "${DMG_PATH}"
rm -rf "${APP_BUNDLE}"

echo "==> 6. 完成。产物只有 zip 和 DMG，打开映像后再打开里面的应用。"
echo "==> zip: ${ZIP_PATH}"
echo "==> dmg: ${DMG_PATH}"
echo "==> 打开安装包: open \"${DMG_PATH}\""
