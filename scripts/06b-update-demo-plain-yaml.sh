#!/usr/bin/env bash
set -euo pipefail

GITEA_USER="gitops-admin"
GITEA_PASS="ChangeMe123!"
GITEA_HOST="gitea.lab.local:8080"
REPO_NAME="gitops-repo"

echo "[before] current whoami app state:"
argocd app get demo-plain-yaml --refresh || true
kubectl -n demo-plain-yaml get pods 2>/dev/null || true

WORKDIR="$(mktemp -d)"
git clone "http://${GITEA_USER}:${GITEA_PASS}@${GITEA_HOST}/${GITEA_USER}/${REPO_NAME}.git" "${WORKDIR}"
cd "${WORKDIR}"

# --- the actual "update" ---
# scale out replicas on the plain-YAML app (no Helm chart involved at all --
# this is a bare Deployment manifest, GitOps'd the same way as anything else)
sed -i.bak \
  -e 's/replicas: 2/replicas: 4/' \
  apps/plain-yaml-app/deployment.yaml
rm -f apps/plain-yaml-app/deployment.yaml.bak

git -c user.name="${GITEA_USER}" -c user.email="gitops-admin@lab.local" \
  add -A
git -c user.name="${GITEA_USER}" -c user.email="gitops-admin@lab.local" \
  commit -m "whoami: scale to 4 replicas"
git push origin main

echo "[info] pushed update to Gitea; ArgoCD self-heal/automated sync will reconcile within its poll interval (60s in this lab, see 02-install-argocd.sh)"
echo "[info] to force immediately: argocd app sync demo-plain-yaml"

argocd app sync demo-plain-yaml || true
argocd app wait demo-plain-yaml --health || true

echo "[after] current whoami app state:"
argocd app get demo-plain-yaml
kubectl -n demo-plain-yaml get pods

echo "[info] traefik/whoami echoes back its own pod hostname per request --"
echo "       curl a few times to see it round-robin across the 4 pods:"
echo "       curl -H 'Host: whoami.lab.local' http://127.0.0.1:8080/ | grep Hostname"
