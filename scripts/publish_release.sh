#!/usr/bin/env bash
set -euo pipefail

# 在与 APP_VERSION 一致的干净标签上打包并上传 GitHub Release。
# 失败时不改版本号。同一标签可以重复上传。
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
ZIP_URL="https://github.com/AeroSheepZ/CanopyDeck/releases/download/${GIT_TAG}/CanopyDeck-macos.zip"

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

if gh release view "${GIT_TAG}" >/dev/null 2>&1; then
    gh release upload "${GIT_TAG}" "${DMG_PATH}" "${ZIP_PATH}" "${APPCAST_PATH}" --clobber
else
    gh release create "${GIT_TAG}" "${DMG_PATH}" "${ZIP_PATH}" "${APPCAST_PATH}" \
        --title "${GIT_TAG}" \
        --notes "${NOTES}"
fi

echo "==> 已发布 ${GIT_TAG}"
