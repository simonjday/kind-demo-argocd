#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="kind-demo-argocd"
KIND_CONFIG="$(dirname "$0")/../kind/kind-config.yaml"

if kind get clusters | grep -q "^${CLUSTER_NAME}$"; then
  echo "[skip] cluster ${CLUSTER_NAME} already exists"
else
  kind create cluster --config "${KIND_CONFIG}"
fi

kubectl cluster-info --context "kind-${CLUSTER_NAME}"

# nginx ingress controller (kind-specific manifest, handles the ingress-ready node label)
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/kind/deploy.yaml

kubectl wait --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller \
  --timeout=180s \
  --context "kind-${CLUSTER_NAME}" \
  -n ingress-nginx

echo "[done] cluster + ingress-nginx ready"
