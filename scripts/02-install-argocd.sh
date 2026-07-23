#!/usr/bin/env bash
set -euo pipefail

NS="argocd"

helm repo add argo https://argoproj.github.io/argo-helm --force-update
helm repo update

cat > /tmp/argocd-values.yaml <<'EOF'
configs:
  params:
    server.insecure: true   # TLS terminated at ingress in this lab
  cm:
    # argo-helm's chart default here is the literal placeholder
    # https://argocd.example.com -- left unset, ArgoCD uses that for
    # redirects including logout, sending the browser to a domain that
    # doesn't exist instead of back to this lab's actual host.
    url: http://argocd.lab.local:8080
    # Default is 180s. Shortened for live demos so the git-push -> sync gap
    # doesn't drag; in production leave this at default or higher and rely
    # on a webhook for responsiveness instead (see DEMO.md postscript).
    timeout.reconciliation: 60s
server:
  ingress:
    enabled: true
    ingressClassName: nginx
    hostname: argocd.lab.local
    annotations:
      nginx.ingress.kubernetes.io/backend-protocol: "HTTP"
EOF

helm upgrade --install argocd argo/argo-cd \
  --version 7.7.11 \
  --namespace "${NS}" \
  --create-namespace \
  -f /tmp/argocd-values.yaml \
  --wait

echo "[done] argocd installed in namespace ${NS}"
echo "add to /etc/hosts: 127.0.0.1 argocd.lab.local"
echo "browse to: http://argocd.lab.local:8080  (port 8080 required, not 80)"
echo "initial admin password:"
kubectl -n "${NS}" get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d
echo
