#!/usr/bin/env bash
set -euo pipefail

# ALTERNATIVE to scripts/05-bootstrap-argocd-apps.sh -- use this one INSTEAD
# of that one, not alongside it, if you want direct Application management
# rather than app-of-apps. See DEMO.md's "Decision guide" section for when
# this is the better fit (small number of apps, one maintainer, no need for
# other teams to self-service onboard an app via a pull request).
#
# Note: if you use this script, argocd-apps/*.yaml don't need to be pushed
# to Gitea at all -- ArgoCD never reads them from Git in this mode, they're
# applied directly, right here. You can skip templating them into
# scripts/04-init-gitea-repo.sh's commit if you go this route exclusively.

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

# Apply both demo Applications directly -- no app-of-apps layer. envsubst
# resolves ${GITEA_REPO_URL} here, at apply-time, for every Application in
# one place -- do NOT apply root-app-of-apps.yaml if you're using this script.
for f in "${ROOT_DIR}"/argocd-apps/app-*.yaml; do
  envsubst < "${f}" | kubectl apply -f -
done

echo "[done] demo-plain-yaml and demo-helm-podinfo Applications registered directly; check: argocd app list"
