# kind-demo-argocd

A fully local GitOps lab — **kind + ArgoCD + Gitea**, running entirely in
Docker on a laptop. Git is the only source of truth: commit a change, ArgoCD
reconciles the cluster to match. No cloud account, no shared cluster.

Built and documented step-by-step (including every bug hit along the way) in
[**this Medium post**](https://medium.com/@simonjday/i-broke-my-own-gitops-demo-three-times-before-it-taught-me-anything-602279356591) — the short version is below; the full write-up,
including a decision guide for app-of-apps vs. direct Application management,
is in [`DEMO.md`](./DEMO.md).

## What's here

- A 3-node `kind` cluster, ArgoCD, and Gitea, installed via Helm
- Two example apps managed via the **app-of-apps** pattern: a plain-YAML app
  (`traefik/whoami`) and a Helm chart app (`podinfo`) with values tracked in Git
- A documented, scripted **alternative**: direct Application management, for
  when you don't need self-service app onboarding (see `DEMO.md`'s decision guide)
- A ready-to-copy third-app example (Grafana) demonstrating onboarding a new
  app with nothing but a `git commit`
- A full narrative of what broke and why: macOS `.local` DNS quirks, a 2025
  Bitnami/Broadcom image-pull break, and two ArgoCD templating gotchas
  specific to app-of-apps

## Quick start

Requires Docker Desktop (Apple Silicon or otherwise), `kind`, `kubectl`,
`helm`, `git`, the `argocd` CLI, and `envsubst`.

```bash
./scripts/01-create-cluster.sh        # kind cluster + ingress-nginx
./scripts/02-install-argocd.sh        # ArgoCD via Helm
./scripts/03-install-gitea.sh         # Gitea via Helm
./scripts/04-init-gitea-repo.sh       # pushes apps/ + argocd-apps/ to Gitea
./scripts/05-bootstrap-argocd-apps.sh # applies the root app-of-apps
```

Full prerequisites, `/etc/hosts` setup, verification steps, the update flow,
adding/removing apps, and a decision guide for app-of-apps vs. direct
management are all in [`DEMO.md`](./DEMO.md).

## Repo layout

```
kind/               kind cluster config
scripts/            01-07, numbered run order (+ a direct-management alternative to 05)
argocd-apps/        Application manifests (root + the two default apps)
gitops-repo/        the actual application source ArgoCD watches (Helm values, plain YAML)
examples/           a ready-to-copy third app (Grafana) demonstrating onboarding
DEMO.md             full write-up: architecture, decision guide, troubleshooting
```

## License

MIT — see [`LICENSE`](./LICENSE).
