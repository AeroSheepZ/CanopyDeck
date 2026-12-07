#!/usr/bin/env bash
set -euo pipefail

# 在与 APP_VERSION 一致的干净标签上打包，并把同一套安装包上传到源码仓库和安装包仓库。
# 失败时不改版本号。同一标签可以重复上传。先传源码仓库，再传安装包仓库。
# 两份 appcast 的校验和与签名相同，zipURL 各自指向自己所在的仓库。
# 上传后的文件名必须是 appcast.json。gh 用本地文件名作为资源名。
# 询问顺序须与 AppUpdateFeed.LATEST_URLS 一致。安装包仓库的标签打在该仓库的 main 上，不推送源码。
# 源码仓库的标签必须已经在远端，并且就是当前提交。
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
# 只剥注解标签。轻量标签的 ^{} 没有结果，同样拒绝。
LOCAL_SHA="$(git rev-parse HEAD)"
REMOTE_TAG="$(git ls-remote origin "refs/tags/${GIT_TAG}^{}")"
REMOTE_SHA="${REMOTE_TAG%%$'\t'*}"
if [[ -z "${REMOTE_SHA}" || "${REMOTE_SHA}" != "${LOCAL_SHA}" ]]; then
    echo "错误：远端标签 ${GIT_TAG} 不存在，或不是当前提交。先推送标签再发版" >&2
    exit 1
fi

KEY_PATH="${HOME}/.config/canopydeck/update-ed25519.key"
if [[ ! -f "${KEY_PATH}" ]]; then
    echo "错误：缺少更新签名私钥 ${KEY_PATH}" >&2
    exit 1
fi

# 安装脚本的两个地址都必须写在 README 里。
SOURCE_REPO="AeroSheepZ/CanopyDeck"
RELEASE_REPO="AeroSheepZ/CanopyDeckReleases"
for repo in "${SOURCE_REPO}" "${RELEASE_REPO}"; do
    public_install_url="https://github.com/${repo}/releases/latest/download/install_release.sh"
    if ! grep -Fq "${public_install_url}" README.md; then
        echo "错误：README 缺少安装地址 ${public_install_url}" >&2
        exit 1
    fi
    zip_prefix="https://github.com/${repo}/releases/download/"
    if ! grep -Fq "${zip_prefix}" scripts/install_release.sh; then
        echo "错误：安装脚本缺少安装包地址前缀 ${zip_prefix}" >&2
        exit 1
    fi
done

# 安装脚本里的公钥和更新地址必须与应用内更新同一处。校验器内嵌字节必须与 scripts/verify-release 一致。
SWIFT_KEY="$(sed -n 's/.*PUBLIC_KEY_BASE64 = "\([^"]*\)".*/\1/p' Sources/CanopyDeck/Update/AppUpdater.swift)"
SWIFT_URLS="$(grep -o 'https://github.com/AeroSheepZ/[A-Za-z0-9_.-]*/releases/latest/download/appcast.json' Sources/CanopyDeck/Update/AppUpdater.swift)"
SCRIPT_KEY="$(sed -n 's/^PUBLIC_KEY="\([^"]*\)"/\1/p' scripts/install_release.sh)"
SCRIPT_URLS="$(grep -o 'https://github.com/AeroSheepZ/[A-Za-z0-9_.-]*/releases/latest/download/appcast.json' scripts/install_release.sh)"
SCRIPT_PIN="$(sed -n 's/^VERIFIER_SHA256="\([^"]*\)"/\1/p' scripts/install_release.sh)"
if [[ -z "${SWIFT_KEY}" || "${SWIFT_KEY}" != "${SCRIPT_KEY}" ]]; then
    echo "错误：安装脚本公钥与 AppUpdateSignature.PUBLIC_KEY_BASE64 不一致" >&2
    exit 1
fi
if [[ -z "${SWIFT_URLS}" || "${SWIFT_URLS}" != "${SCRIPT_URLS}" ]]; then
    echo "错误：安装脚本的更新地址与 AppUpdateFeed.LATEST_URLS 不一致" >&2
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
SOURCE_APPCAST="${PROJECT_DIR}/build/appcast.json"
RELEASE_FEED_DIR="${PROJECT_DIR}/build/release-feed"
RELEASE_APPCAST="${RELEASE_FEED_DIR}/appcast.json"
SIGNER="$(mktemp)"
swiftc "${PROJECT_DIR}/scripts/SignUpdate.swift" -o "${SIGNER}"
SIGNATURE_TEXT="$("${SIGNER}" "${ZIP_PATH}" "${KEY_PATH}")"
rm -f "${SIGNER}"
SHA256="$(printf '%s\n' "${SIGNATURE_TEXT}" | sed -n '1p')"
SIGNATURE="$(printf '%s\n' "${SIGNATURE_TEXT}" | sed -n '2p')"
NOTES="$(git tag -l --format='%(contents:subject)' "${GIT_TAG}")"
RELEASE_NOTES="${NOTES}"$'

'"源码在 ${SOURCE_REPO} 的同名标签。"
SIZE="$(stat -f%z "${ZIP_PATH}")"
NOTES_JSON="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "${NOTES}")"
INSTALL_SCRIPT="${PROJECT_DIR}/scripts/install_release.sh"

write_appcast() {
    local repo="$1"
    local path="$2"
    local zip_url="https://github.com/${repo}/releases/download/${GIT_TAG}/CanopyDeck-macos.zip"
    cat > "${path}" <<EOF
{
  "version": "${APP_VERSION}",
  "build": ${APP_BUILD_VERSION},
  "notes": ${NOTES_JSON},
  "zipURL": "${zip_url}",
  "zipSize": ${SIZE},
  "zipSHA256": "${SHA256}",
  "zipSignature": "${SIGNATURE}"
}
EOF
}

upload_release() {
    local repo="$1"
    local appcast="$2"
    local notes="$3"
    if gh release view "${GIT_TAG}" --repo "${repo}" >/dev/null 2>&1; then
        gh release upload "${GIT_TAG}" "${DMG_PATH}" "${ZIP_PATH}" "${appcast}" "${INSTALL_SCRIPT}" --repo "${repo}" --clobber
        if [[ "${repo}" == "${RELEASE_REPO}" ]]; then
            gh release edit "${GIT_TAG}" --repo "${repo}" --notes "${notes}"
        fi
        return
    fi
    if [[ "${repo}" == "${RELEASE_REPO}" ]]; then
        gh release create "${GIT_TAG}" "${DMG_PATH}" "${ZIP_PATH}" "${appcast}" "${INSTALL_SCRIPT}" \
            --repo "${repo}" \
            --target main \
            --title "${GIT_TAG}" \
            --notes "${notes}"
    else
        gh release create "${GIT_TAG}" "${DMG_PATH}" "${ZIP_PATH}" "${appcast}" "${INSTALL_SCRIPT}" \
            --repo "${repo}" \
            --verify-tag \
            --title "${GIT_TAG}" \
            --notes "${notes}"
    fi
}

mkdir -p "${RELEASE_FEED_DIR}"
write_appcast "${SOURCE_REPO}" "${SOURCE_APPCAST}"
write_appcast "${RELEASE_REPO}" "${RELEASE_APPCAST}"
for feed in "${SOURCE_APPCAST}" "${RELEASE_APPCAST}"; do
    if [[ "$(basename "${feed}")" != "appcast.json" ]]; then
        echo "错误：更新说明上传后必须叫 appcast.json，当前是 $(basename "${feed}")" >&2
        exit 1
    fi
done
python3 - "${SOURCE_APPCAST}" "${RELEASE_APPCAST}" "${SOURCE_REPO}" "${RELEASE_REPO}" <<'PY'
import json
import sys

source = json.load(open(sys.argv[1], encoding="utf-8"))
release = json.load(open(sys.argv[2], encoding="utf-8"))
source_repo = sys.argv[3]
release_repo = sys.argv[4]
for key in ("version", "build", "notes", "zipSize", "zipSHA256", "zipSignature"):
    if source[key] != release[key]:
        sys.stderr.write("两份更新说明的 %s 不一致\n" % key)
        sys.exit(1)
source_prefix = "https://github.com/%s/releases/download/" % source_repo
release_prefix = "https://github.com/%s/releases/download/" % release_repo
if source["zipURL"] == release["zipURL"]:
    sys.stderr.write("两份更新说明的 zipURL 不应相同\n")
    sys.exit(1)
if not source["zipURL"].startswith(source_prefix) or not release["zipURL"].startswith(release_prefix):
    sys.stderr.write("zipURL 没有指向自己的仓库\n")
    sys.exit(1)
PY
upload_release "${SOURCE_REPO}" "${SOURCE_APPCAST}" "${NOTES}"
upload_release "${RELEASE_REPO}" "${RELEASE_APPCAST}" "${RELEASE_NOTES}"

echo "==> 已发布 ${GIT_TAG}"
