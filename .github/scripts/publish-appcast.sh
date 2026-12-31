#!/usr/bin/env bash
set -euo pipefail

# 使用临时索引将 appcast.xml（及 .nojekyll）原子提交并快进推送到 gh-pages 分支。
# 不切换当前分支、不改动工作区与默认 .git/index、不使用强制推送。
# 用法：
#   bash .github/scripts/publish-appcast.sh <appcast_path> <release_tag> [remote]
APPCAST_PATH="${1:-}"
RELEASE_TAG="${2:-}"
REMOTE="${3:-origin}"

if [[ -z "${APPCAST_PATH}" || -z "${RELEASE_TAG}" ]]; then
    echo "用法：bash .github/scripts/publish-appcast.sh <appcast_path> <release_tag> [remote]" >&2
    exit 1
fi

if [[ -L "${APPCAST_PATH}" || ! -f "${APPCAST_PATH}" || ! -r "${APPCAST_PATH}" || ! -s "${APPCAST_PATH}" ]]; then
    echo "错误：appcast 文件无效、为空或为符号链接（${APPCAST_PATH}）" >&2
    exit 1
fi

if [[ ! "${RELEASE_TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "错误：release_tag 必须符合 vX.Y.Z 格式，当前为 '${RELEASE_TAG}'" >&2
    exit 1
fi
APP_VERSION="${RELEASE_TAG#v}"

if ! grep -q "<sparkle:shortVersionString>${APP_VERSION}</sparkle:shortVersionString>" "${APPCAST_PATH}" || \
   ! grep -q 'sparkle:edSignature=' "${APPCAST_PATH}"; then
    echo "错误：${APPCAST_PATH} 缺少预期版本号 ${APP_VERSION} 或 Ed25519 签名" >&2
    exit 1
fi

REMOTE_HEAD="$(git ls-remote --heads "${REMOTE}" refs/heads/gh-pages)"
PARENT_SHA=""
if [[ -n "${REMOTE_HEAD}" ]]; then
    git fetch "${REMOTE}" "refs/heads/gh-pages:refs/remotes/${REMOTE}/gh-pages"
    PARENT_SHA="$(git rev-parse "refs/remotes/${REMOTE}/gh-pages")"
fi

TMP_DIR="$(mktemp -d)"
trap 'python3 -c "import os, shutil, sys; p=sys.argv[1]; os.path.exists(p) and shutil.rmtree(p, ignore_errors=True)" "${TMP_DIR}"' EXIT
TMP_INDEX="${TMP_DIR}/index"

if [[ -n "${PARENT_SHA}" ]]; then
    GIT_INDEX_FILE="${TMP_INDEX}" git read-tree "${PARENT_SHA}"
fi

APPCAST_BLOB="$(git hash-object -w "${APPCAST_PATH}")"
NOJEKYLL_BLOB="$(printf '' | git hash-object -w --stdin)"

GIT_INDEX_FILE="${TMP_INDEX}" git update-index --add --cacheinfo "100644,${APPCAST_BLOB},appcast.xml"
GIT_INDEX_FILE="${TMP_INDEX}" git update-index --add --cacheinfo "100644,${NOJEKYLL_BLOB},.nojekyll"

TREE_SHA="$(GIT_INDEX_FILE="${TMP_INDEX}" git write-tree)"

if [[ -n "${PARENT_SHA}" ]]; then
    PARENT_TREE="$(git rev-parse "${PARENT_SHA}^{tree}")"
    if [[ "${TREE_SHA}" == "${PARENT_TREE}" ]]; then
        echo "==> gh-pages 上的 appcast.xml 已是最新（${RELEASE_TAG}），跳过推送"
        exit 0
    fi
fi

# 兼容 CI 未配置 git user.name / user.email 的环境
AUTHOR_NAME="${GIT_AUTHOR_NAME:-$(git config user.name || true)}"
AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-$(git config user.email || true)}"
if [[ -z "${AUTHOR_NAME}" ]]; then
    AUTHOR_NAME="github-actions[bot]"
fi
if [[ -z "${AUTHOR_EMAIL}" ]]; then
    AUTHOR_EMAIL="41898282+github-actions[bot]@users.noreply.github.com"
fi
COMMITTER_NAME="${GIT_COMMITTER_NAME:-${AUTHOR_NAME}}"
COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-${AUTHOR_EMAIL}}"

if [[ -n "${PARENT_SHA}" ]]; then
    COMMIT_MSG="chore: 更新 ${RELEASE_TAG} appcast.xml"
    COMMIT_SHA="$(
        GIT_AUTHOR_NAME="${AUTHOR_NAME}" \
        GIT_AUTHOR_EMAIL="${AUTHOR_EMAIL}" \
        GIT_COMMITTER_NAME="${COMMITTER_NAME}" \
        GIT_COMMITTER_EMAIL="${COMMITTER_EMAIL}" \
        git commit-tree "${TREE_SHA}" -p "${PARENT_SHA}" -m "${COMMIT_MSG}"
    )"
else
    COMMIT_MSG="chore: 初始化 ${RELEASE_TAG} appcast.xml"
    COMMIT_SHA="$(
        GIT_AUTHOR_NAME="${AUTHOR_NAME}" \
        GIT_AUTHOR_EMAIL="${AUTHOR_EMAIL}" \
        GIT_COMMITTER_NAME="${COMMITTER_NAME}" \
        GIT_COMMITTER_EMAIL="${COMMITTER_EMAIL}" \
        git commit-tree "${TREE_SHA}" -m "${COMMIT_MSG}"
    )"
fi

git push "${REMOTE}" "${COMMIT_SHA}:refs/heads/gh-pages"
echo "==> 已推送 appcast.xml 到 ${REMOTE}/gh-pages（${COMMIT_SHA}）"
