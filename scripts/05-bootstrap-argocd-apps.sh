#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export GITEA_REPO_URL="http://gitea-http.gitea.svc.cluster.local:3000/gitops-admin/gitops-repo.git"

# Register the Gitea repo credentials with ArgoCD (in-cluster service DNS, HTTP is fine for lab)
kubectl -n argocd create secret generic gitea-repo-creds \
  --from-literal=type=git \
  --from-literal=url="${GITEA_REPO_URL}" \
  --from-literal=username=gitops-admin \
  --from-literal=password='ChangeMe123!' \
  --dry-run=client -o yaml \
  | kubectl -n argocd label -f - --local -o yaml argocd.argoproj.io/secret-type=repo-creds \
  | kubectl apply -f -

# App-of-apps bootstrap: apply ONLY the root Application. Everything else
# (demo-plain-yaml, demo-helm-podinfo) is then pulled in by ArgoCD itself
# from the argocd-apps/ path in Gitea -- root watches that directory and
# applies each file in it as its own Application, so onboarding a future
# app is a git commit, not a second kubectl command.
#
# Prefer direct Application management instead (no self-service onboarding,
# smaller blast radius, one less moving part)? See DEMO.md's "Decision guide"
# section and use scripts/05-bootstrap-argocd-apps-direct.sh instead of this
# one -- the two are mutually exclusive, don't run both.
envsubst < "${ROOT_DIR}/argocd-apps/root-app-of-apps.yaml" | kubectl apply -f -

echo "[done] root app-of-apps registered; check: argocd app list"
