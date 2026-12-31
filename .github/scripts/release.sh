#!/usr/bin/env bash
set -euo pipefail

# CanopyDeck 本地一键发版脚本：测试 -> 打包 -> 签名 appcast.xml -> 推送标签 -> 发布 GitHub Release（仅 DMG/ZIP）-> 推送 gh-pages appcast.xml。
# 用法：
#   bash .github/scripts/release.sh vX.Y.Z [--dry-run]
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "${PROJECT_DIR}"

REPO_SLUG="AeroSheepZ/CanopyDeck"
SPARKLE_KEYCHAIN_ACCOUNT="${SPARKLE_KEYCHAIN_ACCOUNT:-CanopyDeck}"
DRY_RUN=0
RELEASE_TAG=""

for arg in "$@"; do
    case "${arg}" in
        --dry-run)
            DRY_RUN=1
            ;;
        -h|--help)
            echo "用法：bash .github/scripts/release.sh vX.Y.Z [--dry-run]"
            exit 0
            ;;
        *)
            if [[ -n "${RELEASE_TAG}" ]]; then
                echo "错误：多余参数 ${arg}" >&2
                exit 1
            fi
            RELEASE_TAG="${arg}"
            ;;
    esac
done

if [[ ! "${RELEASE_TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "错误：请提供符合 vX.Y.Z 格式的注解标签，当前为 '${RELEASE_TAG}'" >&2
    exit 1
fi
APP_VERSION="${RELEASE_TAG#v}"

# 1. 严格预检（Fail-Fast）
if [[ -n "$(git status --porcelain)" ]]; then
    echo "错误：工作区不干净，请先提交或清理未跟踪改动后再发版" >&2
    exit 1
fi
if [[ "$(git cat-file -t "${RELEASE_TAG}" 2>/dev/null || true)" != "tag" ]]; then
    echo "错误：缺少注解标签 ${RELEASE_TAG}（请先执行 git tag -a ${RELEASE_TAG} -m \"...\"）" >&2
    exit 1
fi
TAG_TARGET="$(git rev-list -n 1 "${RELEASE_TAG}")"
HEAD_SHA="$(git rev-parse HEAD)"
if [[ "${TAG_TARGET}" != "${HEAD_SHA}" ]]; then
    echo "错误：标签 ${RELEASE_TAG} 指向 ${TAG_TARGET}，与当前 HEAD (${HEAD_SHA}) 不一致" >&2
    exit 1
fi
TAG_NOTES="$(git tag -l --format='%(contents)' "${RELEASE_TAG}")"
if [[ -z "${TAG_NOTES//[[:space:]]/}" ]]; then
    echo "错误：注解标签 ${RELEASE_TAG} 缺少发布说明内容" >&2
    exit 1
fi

if [[ "${DRY_RUN}" -eq 0 ]]; then
    CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
    if [[ "${CURRENT_BRANCH}" != "main" ]]; then
        echo "错误：正式发版必须在 main 分支执行，当前为 ${CURRENT_BRANCH}" >&2
        exit 1
    fi
    command -v gh >/dev/null 2>&1 || { echo "错误：未安装 gh CLI" >&2; exit 1; }
    gh auth status >/dev/null 2>&1 || { echo "错误：gh CLI 未登录" >&2; exit 1; }
fi

GEN_KEYS="${PROJECT_DIR}/.build/artifacts/sparkle/Sparkle/bin/generate_keys"
GEN_APPCAST="${PROJECT_DIR}/.build/artifacts/sparkle/Sparkle/bin/generate_appcast"
if [[ ! -x "${GEN_APPCAST}" || ! -x "${GEN_KEYS}" ]]; then
    echo "错误：未找到 Sparkle 工具（请先执行 swift package resolve）" >&2
    exit 1
fi

EXPECTED_PUB_KEY="$(awk -F'"' '/^SPARKLE_PUBLIC_KEY=/{print $2; exit}' .github/scripts/package.sh)"
if [[ -z "${EXPECTED_PUB_KEY}" ]]; then
    echo "错误：无法从 .github/scripts/package.sh 读取 SPARKLE_PUBLIC_KEY" >&2
    exit 1
fi

APPCAST_KEY_MODE=""
if [[ -n "${SPARKLE_ED25519_KEY:-}" ]]; then
    APPCAST_KEY_MODE="env"
    echo "==> 预检：使用环境变量 SPARKLE_ED25519_KEY 签名 appcast.xml"
else
    LOCAL_PUB_KEY="$("${GEN_KEYS}" --account "${SPARKLE_KEYCHAIN_ACCOUNT}" -p 2>/dev/null | tail -n 1 | tr -d '[:space:]' || true)"
    if [[ -z "${LOCAL_PUB_KEY}" || "${LOCAL_PUB_KEY}" == ERROR* ]]; then
        echo "错误：本机钥匙串未找到 Sparkle 签名密钥（account=${SPARKLE_KEYCHAIN_ACCOUNT}），也未设置 SPARKLE_ED25519_KEY" >&2
        exit 1
    fi
    if [[ "${LOCAL_PUB_KEY}" != "${EXPECTED_PUB_KEY}" ]]; then
        echo "错误：本机 Sparkle 公钥 (${LOCAL_PUB_KEY}) 与 package.sh (${EXPECTED_PUB_KEY}) 不一致" >&2
        exit 1
    fi
    APPCAST_KEY_MODE="keychain"
    echo "==> 预检：钥匙串 Sparkle 密钥校验一致（account=${SPARKLE_KEYCHAIN_ACCOUNT}）"
fi

# 2. 运行测试与正式打包
echo "==> 1. 运行单元测试..."
swift test --build-system swiftbuild

echo "==> 2. 打包正式版 ${RELEASE_TAG}..."
RELEASE_TAG="${RELEASE_TAG}" bash .github/scripts/package.sh

# 3. 签名生成 appcast.xml
echo "==> 3. 生成 Sparkle appcast.xml..."
WORK_DIR="$(mktemp -d)"
trap 'python3 -c "import os, shutil, sys; p=sys.argv[1]; os.path.exists(p) and shutil.rmtree(p, ignore_errors=True)" "${WORK_DIR}"' EXIT

FEED_DIR="${WORK_DIR}/feed"
mkdir -p "${FEED_DIR}"
cp build/CanopyDeck-macos.zip "${FEED_DIR}/CanopyDeck-macos.zip"
printf '%s\n' "${TAG_NOTES}" > "${FEED_DIR}/CanopyDeck-macos.md"

if [[ "${APPCAST_KEY_MODE}" == "env" ]]; then
    printf '%s' "${SPARKLE_ED25519_KEY}" | "${GEN_APPCAST}" \
        --ed-key-file - \
        --embed-release-notes \
        --download-url-prefix "https://github.com/${REPO_SLUG}/releases/download/${RELEASE_TAG}/" \
        --link "https://github.com/${REPO_SLUG}/releases/tag/${RELEASE_TAG}" \
        -o "${FEED_DIR}/appcast.xml" \
        "${FEED_DIR}"
else
    "${GEN_APPCAST}" \
        --account "${SPARKLE_KEYCHAIN_ACCOUNT}" \
        --embed-release-notes \
        --download-url-prefix "https://github.com/${REPO_SLUG}/releases/download/${RELEASE_TAG}/" \
        --link "https://github.com/${REPO_SLUG}/releases/tag/${RELEASE_TAG}" \
        -o "${FEED_DIR}/appcast.xml" \
        "${FEED_DIR}"
fi

cp "${FEED_DIR}/appcast.xml" build/appcast.xml

if ! grep -q "<sparkle:shortVersionString>${APP_VERSION}</sparkle:shortVersionString>" build/appcast.xml || \
   ! grep -q 'sparkle:edSignature=' build/appcast.xml; then
    echo "错误：生成的 build/appcast.xml 缺少预期版本号或 Ed25519 签名" >&2
    exit 1
fi

echo "==> appcast.xml 校验通过：build/appcast.xml"

if [[ "${DRY_RUN}" -eq 1 ]]; then
    echo "==> dry-run 完成（未推送标签，未发布 GitHub Release，未更新 gh-pages）："
    ls -lh build/CanopyDeck.dmg build/CanopyDeck-macos.zip build/appcast.xml
    exit 0
fi

# 4. 推送并发布 GitHub Release（先上线安装包，再发布更新源，避免下载 404）
echo "==> 4. 推送 main 与标签 ${RELEASE_TAG}..."
git push origin main "${RELEASE_TAG}"

NOTES_FILE="${WORK_DIR}/release-notes.md"
printf '%s\n' "${TAG_NOTES}" > "${NOTES_FILE}"

echo "==> 5. 上传资产到 GitHub Releases..."
if gh release view "${RELEASE_TAG}" >/dev/null 2>&1; then
    gh release upload "${RELEASE_TAG}" \
        build/CanopyDeck.dmg \
        build/CanopyDeck-macos.zip \
        --clobber
else
    gh release create "${RELEASE_TAG}" \
        build/CanopyDeck.dmg \
        build/CanopyDeck-macos.zip \
        --title "${RELEASE_TAG}" \
        --notes-file "${NOTES_FILE}"
fi

echo "==> 6. 发布 appcast.xml 到 gh-pages..."
bash .github/scripts/publish-appcast.sh build/appcast.xml "${RELEASE_TAG}"

FEED_URL="$(awk -F'"' '/^SPARKLE_FEED_URL=/{print $2; exit}' .github/scripts/package.sh)"
echo "==> 7. 回读校验 Release 与 gh-pages..."
gh release view "${RELEASE_TAG}" --json tagName,url,assets
git ls-remote --heads origin refs/heads/gh-pages
echo "==> 更新源 URL：${FEED_URL}"
echo "==> 发版完成：${RELEASE_TAG}"
