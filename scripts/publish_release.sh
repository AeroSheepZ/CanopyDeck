#!/usr/bin/env bash
set -euo pipefail

# 在与 APP_VERSION 一致的干净标签上打包，并把安装包上传到公开仓库。
# 失败时不改版本号。同一标签可以重复上传。
# 仓库名须与 AppUpdateFeed.LATEST_URL 一致。标签打在该仓库的 main 上，不推送源码标签。
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${PROJECT_DIR}"

APP_VERSION="$(sed -n 's/^APP_VERSION="\(.*\)"/\1/p' scripts/build_app.sh)"
APP_BUILD_VERSION="$(sed -n 's/^APP_BUILD_VERSION="\(.*\)"/\1/p' scripts/build_app.sh)"
GIT_TAG="$(git describe --exact-match --tags HEAD 2>/dev/null || true)"
TAG_VERSION="${GIT_TAG#v}"

if [[ -z "${GIT_TAG}" || "${TAG_VERSION}" != "${APP_VERSION}" ]]; then
    echo "错误：当前提交不是与 APP_VERSION 一致的标签" >&2
    exit 1
fi
if [[ -n "$(git status --porcelain)" ]]; then
    echo "错误：工作区不干净，不能发版" >&2
    exit 1
fi

KEY_PATH="${HOME}/.config/canopydeck/update-ed25519.key"
if [[ ! -f "${KEY_PATH}" ]]; then
    echo "错误：缺少更新签名私钥 ${KEY_PATH}" >&2
    exit 1
fi

# 源码仓库是私有的，安装脚本必须出现在公开的发布仓库地址上。
RELEASE_REPO="AeroSheepZ/CanopyDeckReleases"
PUBLIC_INSTALL_URL="https://github.com/${RELEASE_REPO}/releases/latest/download/install_release.sh"
if ! grep -q "${PUBLIC_INSTALL_URL}" README.md; then
    echo "错误：README 的安装地址不是公开仓库 ${PUBLIC_INSTALL_URL}" >&2
    exit 1
fi

# 安装脚本里的公钥和更新地址必须与应用内更新同一处。校验器内嵌字节必须与 scripts/verify-release 一致。
SWIFT_KEY="$(sed -n 's/.*PUBLIC_KEY_BASE64 = "\([^"]*\)".*/\1/p' Sources/CanopyDeck/Update/AppUpdater.swift)"
SWIFT_URL="$(sed -n 's/.*LATEST_URL = URL(string: "\([^"]*\)").*/\1/p' Sources/CanopyDeck/Update/AppUpdater.swift)"
SCRIPT_KEY="$(sed -n 's/^PUBLIC_KEY="\([^"]*\)"/\1/p' scripts/install_release.sh)"
SCRIPT_URL="$(sed -n 's/^APPCAST_URL="\([^"]*\)"/\1/p' scripts/install_release.sh)"
SCRIPT_PIN="$(sed -n 's/^VERIFIER_SHA256="\([^"]*\)"/\1/p' scripts/install_release.sh)"
if [[ -z "${SWIFT_KEY}" || "${SWIFT_KEY}" != "${SCRIPT_KEY}" ]]; then
    echo "错误：安装脚本公钥与 AppUpdateSignature.PUBLIC_KEY_BASE64 不一致" >&2
    exit 1
fi
if [[ -z "${SWIFT_URL}" || "${SWIFT_URL}" != "${SCRIPT_URL}" ]]; then
    echo "错误：安装脚本的更新地址与 AppUpdateFeed.LATEST_URL 不一致" >&2
    exit 1
fi
VERIFIER_FILE_HASH="$(shasum -a 256 scripts/verify-release | awk '{print $1}')"
EXTRACTED="$(mktemp)"
sed -n '/^# verifier-begin$/,/^# verifier-end$/p' scripts/install_release.sh | sed '1d;$d' | base64 -D -o "${EXTRACTED}"
EMBEDDED_HASH="$(shasum -a 256 "${EXTRACTED}" | awk '{print $1}')"
rm -f "${EXTRACTED}"
if [[ "${VERIFIER_FILE_HASH}" != "${SCRIPT_PIN}" || "${VERIFIER_FILE_HASH}" != "${EMBEDDED_HASH}" ]]; then
    echo "错误：安装脚本内嵌的校验器与 scripts/verify-release 不一致" >&2
    exit 1
fi
SCRIPT_HASH="$(shasum -a 256 scripts/install_release.sh | awk '{print $1}')"
if ! grep -q "${SCRIPT_HASH}" README.md; then
    echo "错误：README 里的安装脚本校验和与 scripts/install_release.sh 不一致" >&2
    exit 1
fi

bash scripts/build_app.sh

ZIP_PATH="${PROJECT_DIR}/build/CanopyDeck-macos.zip"
DMG_PATH="${PROJECT_DIR}/build/CanopyDeck.dmg"
APPCAST_PATH="${PROJECT_DIR}/build/appcast.json"
SIGNER="$(mktemp)"
swiftc "${PROJECT_DIR}/scripts/SignUpdate.swift" -o "${SIGNER}"
SIGNATURE_TEXT="$("${SIGNER}" "${ZIP_PATH}" "${KEY_PATH}")"
rm -f "${SIGNER}"
SHA256="$(printf '%s\n' "${SIGNATURE_TEXT}" | sed -n '1p')"
SIGNATURE="$(printf '%s\n' "${SIGNATURE_TEXT}" | sed -n '2p')"
NOTES="$(git tag -l --format='%(contents:subject)' "${GIT_TAG}")"
SIZE="$(stat -f%z "${ZIP_PATH}")"
NOTES_JSON="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "${NOTES}")"
ZIP_URL="https://github.com/${RELEASE_REPO}/releases/download/${GIT_TAG}/CanopyDeck-macos.zip"

cat > "${APPCAST_PATH}" <<EOF
{
  "version": "${APP_VERSION}",
  "build": ${APP_BUILD_VERSION},
  "notes": ${NOTES_JSON},
  "zipURL": "${ZIP_URL}",
  "zipSize": ${SIZE},
  "zipSHA256": "${SHA256}",
  "zipSignature": "${SIGNATURE}"
}
EOF

INSTALL_SCRIPT="${PROJECT_DIR}/scripts/install_release.sh"
if gh release view "${GIT_TAG}" --repo "${RELEASE_REPO}" >/dev/null 2>&1; then
    gh release upload "${GIT_TAG}" "${DMG_PATH}" "${ZIP_PATH}" "${APPCAST_PATH}" "${INSTALL_SCRIPT}" --repo "${RELEASE_REPO}" --clobber
else
    gh release create "${GIT_TAG}" "${DMG_PATH}" "${ZIP_PATH}" "${APPCAST_PATH}" "${INSTALL_SCRIPT}" \
        --repo "${RELEASE_REPO}" \
        --target main \
        --title "${GIT_TAG}" \
        --notes "${NOTES}"
fi

echo "==> 已发布 ${GIT_TAG}"
