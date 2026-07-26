#!/usr/bin/env bash
set -euo pipefail

GITEA_USER="gitops-admin"
GITEA_PASS="ChangeMe123!"
GITEA_HOST="gitea.lab.local:8080"
REPO_NAME="gitops-repo"

echo "[before] current podinfo app state:"
argocd app get demo-helm-podinfo --refresh || true

WORKDIR="$(mktemp -d)"
git clone "http://${GITEA_USER}:${GITEA_PASS}@${GITEA_HOST}/${GITEA_USER}/${REPO_NAME}.git" "${WORKDIR}"
cd "${WORKDIR}"

# --- the actual "update" ---
# 1. scale out replicas
# 2. change the podinfo UI message to prove the new version is live
#    (ui.color is set too, but the podinfo UI doesn't render it prominently --
#    the message text is the reliable visual cue, not the background color)
sed -i.bak \
  -e 's/^replicaCount:.*/replicaCount: 3/' \
  apps/helm-app/values.yaml
sed -i.bak \
  -e 's/message: .*/message: "v2 - updated via GitOps, chart bumped"/' \
  -e 's/color: .*/color: "#c0392b"/' \
  apps/helm-app/values.yaml
rm -f apps/helm-app/values.yaml.bak

# 3. bump the chart's targetRevision in the Application spec (helm chart
#    version upgrade). This is a git commit, not a kubectl command, because
#    this lab uses app-of-apps: root watches argocd-apps/ in Gitea and
#    applies this file for us. (If you're running the direct-management
#    alternative instead -- scripts/05-bootstrap-argocd-apps-direct.sh --
#    this same edit would need `kubectl apply` against the live cluster
#    instead of a commit here, since nothing would be reading this file
#    from Git in that mode.)
sed -i.bak \
  -e 's/targetRevision: "6.7.1"/targetRevision: "6.8.0"/' \
  argocd-apps/app-helm.yaml
rm -f argocd-apps/app-helm.yaml.bak

git -c user.name="${GITEA_USER}" -c user.email="gitops-admin@lab.local" \
  add -A
git -c user.name="${GITEA_USER}" -c user.email="gitops-admin@lab.local" \
  commit -m "bump podinfo chart to 6.8.0, replicas 1->3, update UI message"
git push origin main

echo "[info] pushed update to Gitea; ArgoCD self-heal/automated sync will reconcile within its poll interval (60s in this lab, see 02-install-argocd.sh)"
echo "[info] to force immediately: argocd app sync demo-helm-podinfo"

argocd app sync demo-helm-podinfo || true
argocd app wait demo-helm-podinfo --health || true

echo "[after] current podinfo app state:"
argocd app get demo-helm-podinfo
kubectl -n demo-helm-podinfo get pods
