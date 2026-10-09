#!/usr/bin/env bash
set -euo pipefail

# CanopyDeck 插件标准打包脚本 (.canopyplugin bundle)
# 用法: bash scripts/build_plugin.sh --path <插件源码或可执行路径> [--name <插件名>] [--id <BundleID>] [--output <输出目录>]

PLUGIN_PATH=""
PLUGIN_NAME=""
BUNDLE_ID=""
OUTPUT_DIR=""
API_VERSION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --path)
            PLUGIN_PATH="$2"
            shift 2
            ;;
        --name)
            PLUGIN_NAME="$2"
            shift 2
            ;;
        --id)
            BUNDLE_ID="$2"
            shift 2
            ;;
        --output)
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --api-version)
            API_VERSION="$2"
            shift 2
            ;;
        -h|--help)
            echo "CanopyDeck 插件标准打包脚本 (.canopyplugin bundle)"
            echo "用法: bash scripts/build_plugin.sh --path <插件源码或可执行路径> [选项]"
            echo "选项:"
            echo "  --name <插件名>       插件名称 (默认取目录名)"
            echo "  --id <BundleID>      Bundle 标识符 (默认: com.canopydeck.plugin.<name>)"
            echo "  --output <输出目录>   打包产物输出目录 (默认: ./build/Plugins)"
            echo "  --api-version <版本> SPI 契约版本号 (默认: 读取 CanopyPluginXPCConstants.currentAPIVersion)"
            echo "  -h, --help           显示此帮助信息"
            exit 0
            ;;
        *)
            echo "未知参数: $1" >&2
            exit 1
            ;;
    esac
done

if [[ -z "${PLUGIN_PATH}" ]]; then
    echo "错误: 必须通过 --path 指定插件工程路径或可执行文件" >&2
    echo "用法示例: bash scripts/build_plugin.sh --path ./SamplePlugin --name SamplePlugin" >&2
    exit 1
fi

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -z "${API_VERSION}" ]]; then
    SPI_FILE="${PROJECT_DIR}/Sources/CanopyPluginSPI/CanopyPluginXPCTransport.swift"
    API_VERSION="$(sed -n 's/.*currentAPIVersion: Int = \([0-9][0-9]*\).*/\1/p' "${SPI_FILE}")"
    if [[ -z "${API_VERSION}" ]]; then
        echo "错误: 无法从 ${SPI_FILE} 读取 currentAPIVersion" >&2
        exit 1
    fi
fi
if [[ -z "${OUTPUT_DIR}" ]]; then
    OUTPUT_DIR="${PROJECT_DIR}/build/Plugins"
fi

if [[ -z "${PLUGIN_NAME}" ]]; then
    PLUGIN_NAME="$(basename "${PLUGIN_PATH}")"
fi

if [[ -z "${BUNDLE_ID}" ]]; then
    LOWER_NAME="$(echo "${PLUGIN_NAME}" | tr '[:upper:]' '[:lower:]')"
    BUNDLE_ID="com.canopydeck.plugin.${LOWER_NAME}"
fi

echo "==> 1. 准备插件二进制: ${PLUGIN_NAME}..."

EXEC_BIN=""
if [[ -f "${PLUGIN_PATH}" && -x "${PLUGIN_PATH}" ]]; then
    EXEC_BIN="${PLUGIN_PATH}"
elif [[ -d "${PLUGIN_PATH}" && -f "${PLUGIN_PATH}/Package.swift" ]]; then
    echo "==> 正在编译 SPM 插件工程..."
    pushd "${PLUGIN_PATH}" > /dev/null
    swift build -c release
    BIN_DIR="$(swift build -c release --show-bin-path)"
    EXEC_BIN="${BIN_DIR}/${PLUGIN_NAME}"
    popd > /dev/null
else
    echo "错误: 找不到可执行的插件二进制或合法的 SPM 工程: ${PLUGIN_PATH}" >&2
    exit 1
fi

if [[ ! -f "${EXEC_BIN}" ]]; then
    echo "错误: 目标可执行文件不存在: ${EXEC_BIN}" >&2
    exit 1
fi

BUNDLE_DIR="${OUTPUT_DIR}/${PLUGIN_NAME}.canopyplugin"
CONTENTS_DIR="${BUNDLE_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"

echo "==> 2. 组装 .canopyplugin Bundle: ${BUNDLE_DIR}..."
rm -rf "${BUNDLE_DIR}"
mkdir -p "${MACOS_DIR}"

cp "${EXEC_BIN}" "${MACOS_DIR}/${PLUGIN_NAME}"
chmod +x "${MACOS_DIR}/${PLUGIN_NAME}"

echo "==> 3. 生成 Info.plist..."
cat <<EOF > "${CONTENTS_DIR}/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${PLUGIN_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${PLUGIN_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>BNDL</string>
    <key>PluginAPIVersion</key>
    <integer>${API_VERSION}</integer>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
</dict>
</plist>
EOF

echo "==> 4. 执行代码签名..."
CERT_NAME="CanopyDeck Development"
SIGN_IDENTITY="-"

if security find-identity -v -p codesigning | grep -q "${CERT_NAME}"; then
    SIGN_IDENTITY="${CERT_NAME}"
    echo "==> 命中本地持久证书: \"${SIGN_IDENTITY}\"。"
elif security find-identity -v -p codesigning | grep -q "Apple Development"; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | grep "Apple Development" | head -n 1 | awk -F '"' '{print $2}')"
    echo "==> 命中 Apple Development 证书: \"${SIGN_IDENTITY}\"。"
else
    echo "==> 安全回落至 Ad-hoc 签名 (-)。"
fi

codesign --force --sign "${SIGN_IDENTITY}" "${BUNDLE_DIR}"

echo "==> 5. 插件打包完成！产物路径:"
echo "    ${BUNDLE_DIR}"
echo "==> 安装提示:"
echo "    开发测试目录: cp -R \"${BUNDLE_DIR}\" ~/Library/Application\\ Support/CanopyDeck/Plugins-Dev/"
echo "    正式用户目录: cp -R \"${BUNDLE_DIR}\" ~/Library/Application\\ Support/CanopyDeck/Plugins/"
