#!/usr/bin/env bash
set -euo pipefail

GITEA_USER="gitops-admin"
GITEA_PASS="ChangeMe123!"
GITEA_HOST="gitea.lab.local:8080"
REPO_NAME="gitops-repo"
DEST="${1:-$HOME/gitops-repo}"

if [ -d "${DEST}/.git" ]; then
  echo "[skip] ${DEST} already a git repo, pulling latest"
  git -C "${DEST}" pull
  exit 0
fi

git clone "http://${GITEA_USER}:${GITEA_PASS}@${GITEA_HOST}/${GITEA_USER}/${REPO_NAME}.git" "${DEST}"

# store credentials so plain `git commit && git push` works without embedding
# the password in the remote URL going forward
git -C "${DEST}" remote set-url origin "http://${GITEA_HOST}/${GITEA_USER}/${REPO_NAME}.git"
git -C "${DEST}" config credential.helper store
echo "http://${GITEA_USER}:${GITEA_PASS}@${GITEA_HOST}" >> ~/.git-credentials

echo "[done] cloned to ${DEST}"
echo "from now on, just:"
echo "  cd ${DEST}"
echo "  \$EDITOR apps/helm-app/values.yaml"
echo "  git add -A && git commit -m 'bump replicas' && git push"
