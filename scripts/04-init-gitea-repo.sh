#!/usr/bin/env bash
set -euo pipefail

GITEA_USER="gitops-admin"
GITEA_PASS="ChangeMe123!"
GITEA_HOST="gitea.lab.local:8080"
REPO_NAME="gitops-repo"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

# 1. create repo via Gitea API (idempotent)
curl -sf -u "${GITEA_USER}:${GITEA_PASS}" \
  -X POST "http://${GITEA_HOST}/api/v1/user/repos" \
  -H "Content-Type: application/json" \
  -d "{\"name\":\"${REPO_NAME}\",\"private\":false,\"auto_init\":false}" \
  || echo "[info] repo may already exist, continuing"

# 2. stage local content (gitops-repo/ + argocd-apps/) into a scratch clone.
# argocd-apps/ is included because this lab uses the app-of-apps pattern:
# ArgoCD's root Application watches this path in Git and applies each file
# in it as its own Application. See DEMO.md's "Decision guide" section if
# you'd rather use direct Application management instead -- scripts/
# 05-bootstrap-argocd-apps-direct.sh is the alternative bootstrap for that.
WORKDIR="$(mktemp -d)"
cd "${WORKDIR}"
git init -b main
cp -r "${ROOT_DIR}/gitops-repo/." .
cp -r "${ROOT_DIR}/argocd-apps" .

# Resolve ${GITEA_REPO_URL} in the Application manifests before committing them.
# These files are read by ArgoCD directly from Gitea -- ArgoCD applies them
# byte-for-byte, it does NOT expand shell/env placeholders, so any $VAR left in
# here at commit time stays a literal string forever (this is what caused
# "failed to get git client for repo ${GITEA_REPO_URL}" the first time round --
# see DEMO.md's "Decision guide" section for the full story).
export GITEA_REPO_URL="http://gitea-http.gitea.svc.cluster.local:3000/gitops-admin/gitops-repo.git"
for f in argocd-apps/*.yaml; do
  envsubst '${GITEA_REPO_URL}' < "${f}" > "${f}.resolved"
  mv "${f}.resolved" "${f}"
done

git add -A
git -c user.name="${GITEA_USER}" -c user.email="gitops-admin@lab.local" \
  commit -m "initial gitops repo: apps + argocd application manifests"

git remote add origin "http://${GITEA_USER}:${GITEA_PASS}@${GITEA_HOST}/${GITEA_USER}/${REPO_NAME}.git"
git push -u origin main --force

echo "[done] pushed content to http://${GITEA_HOST}/${GITEA_USER}/${REPO_NAME}"
echo "GITEA_REPO_URL=http://gitea-http.gitea.svc.cluster.local:3000/${GITEA_USER}/${REPO_NAME}.git"
