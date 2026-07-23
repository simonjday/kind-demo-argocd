#!/usr/bin/env bash
set -euo pipefail

NS="gitea"

helm repo add gitea-charts https://dl.gitea.com/charts/ --force-update
helm repo update

cat > /tmp/gitea-values.yaml <<'EOF'
gitea:
  admin:
    username: gitops-admin
    password: "ChangeMe123!"
    email: "gitops-admin@lab.local"
  config:
    database:
      DB_TYPE: sqlite3
    session:
      PROVIDER: memory
    cache:
      ADAPTER: memory
    queue:
      TYPE: level
    server:
      DOMAIN: gitea.lab.local
      ROOT_URL: http://gitea.lab.local:8080/
    service:
      DISABLE_REGISTRATION: true
# Bitnami's postgresql/redis-cluster subcharts are deliberately disabled here:
# Broadcom moved most free Bitnami image tags off docker.io/bitnami in 2025,
# so the chart's default postgresql/redis-cluster images 404 on pull.
# SQLite + in-memory cache/queue is plenty for a single-user demo git server.
postgresql:
  enabled: false
postgresql-ha:
  enabled: false
redis-cluster:
  enabled: false
redis:
  enabled: false
persistence:
  enabled: true
  size: 2Gi
ingress:
  enabled: true
  className: nginx
  hosts:
    - host: gitea.lab.local
      paths:
        - path: /
          pathType: Prefix
EOF

helm upgrade --install gitea gitea-charts/gitea \
  --version 10.6.0 \
  --namespace "${NS}" \
  --create-namespace \
  -f /tmp/gitea-values.yaml \
  --wait --timeout 5m

echo "[done] gitea installed in namespace ${NS}"
echo "add to /etc/hosts: 127.0.0.1 gitea.lab.local"
echo "browse to: http://gitea.lab.local:8080  (port 8080 required, not 80)"
echo "login: gitops-admin / ChangeMe123!"
