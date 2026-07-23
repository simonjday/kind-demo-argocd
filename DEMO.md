# GitOps Lab Demo: kind + ArgoCD + Gitea (M3 Mac / Docker)

## 1. What this demo builds

A self-contained, local GitOps loop running entirely in Docker on an M3 Mac:

```
┌─────────────────────────────────────────────────────────────────┐
│ kind cluster: kind-demo-argocd (1 control-plane + 2 workers)      │
│                                                                   │
│  ┌───────────────┐        pull        ┌──────────────────────┐  │
│  │ namespace:     │◄───────────────────┤ namespace: argocd    │  │
│  │ gitea          │   (git clone/poll) │  argocd-repo-server   │  │
│  │  gitea-http    │                     │  argocd-application-  │  │
│  │  (git server)  │                     │   controller          │  │
│  └───────┬────────┘                     └──────────┬───────────┘  │
│          │ stores                                   │ reconciles  │
│          ▼                                           ▼             │
│   gitops-repo.git                          ┌─────────────────────┐│
│    ├─ apps/plain-yaml-app/                 │ root (app-of-apps) ││
│    ├─ apps/helm-app/values.yaml            │  ├─ demo-plain-yaml ││
│    └─ argocd-apps/*.yaml                   │  └─ demo-helm-podinfo││
│       (Application definitions)            │     (both namespaces)│
│                                             └─────────────────────┘│
│  ┌────────────────────────────────────────────────────────────┐  │
│  │ ingress-nginx (NodePort 80/443 -> host 8080/8443)           │  │
│  └────────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────┘
      host: argocd.lab.local / gitea.lab.local / whoami.lab.local / podinfo.lab.local -> 127.0.0.1:8080
```

**Git is the single source of truth — including which apps exist.** Nothing
is ever `kubectl apply`'d or `helm upgrade`'d directly against the cluster;
you commit to Gitea, ArgoCD notices (poll or webhook) and reconciles the
cluster to match. This lab uses the **app-of-apps pattern**: one `root`
Application watches the `argocd-apps/` directory in Gitea, and every file in
that directory is itself an `Application` definition that ArgoCD applies for
you. Onboarding a new app is a commit, not a `kubectl` command — see §4 for
why this is the pattern chosen here (many teams landing many apps is the
real target scenario), and §6's "Decision guide" if a smaller, single-
maintainer footprint fits better for you (a direct-management alternative
is documented and scripted throughout).

The only imperative steps are the one-time bootstrap of the cluster itself,
the ArgoCD/Gitea platform installs (a well-known chicken-and-egg problem in
GitOps that no flavor of GitOps fully escapes), and applying the single
`root` Application that kicks everything else off.

## 2. Stack

| Layer | Tool | Version pinned in scripts |
|---|---|---|
| Local Kubernetes | kind | latest stable (3-node: 1 CP + 2 workers) |
| Ingress | ingress-nginx | kind-specific manifest |
| GitOps controller | ArgoCD | Helm chart `argo/argo-cd` 7.7.11 |
| Git server | Gitea | Helm chart `gitea-charts/gitea` 10.6.0, SQLite backend (see note below) |
| Example app (plain YAML) | `traefik/whoami` | v1.10 |
| Example app (Helm chart) | `podinfo` | chart 6.7.1 → 6.8.0 (demo upgrade) |
| Optional third app (Helm chart) | `grafana` | chart 8.5.1 — not deployed by default; a ready-to-copy example under `examples/grafana-third-app/`, see §6 |

## 3. Prerequisites (M3 Mac)

> **Note on Gitea's backend**: the install script disables the chart's bundled
> Bitnami `postgresql`/`redis-cluster` subcharts and runs Gitea on SQLite +
> in-memory cache/queue instead. Broadcom moved most free Bitnami image tags off
> `docker.io/bitnami/*` in 2025, so the chart's default Postgres/Redis images
> 404 on pull (`ImagePullBackOff`). SQLite is fine for a single-user demo git
> server; if you need Postgres for realism, point `postgresql.image.registry`/
> `repository`/`tag` at a maintained Postgres image instead (e.g. plain
> `docker.io/library/postgres`) rather than re-enabling the Bitnami subchart.

Confirms as a single pod, no `gitea-postgresql-0`/`gitea-redis-cluster-*`:

![kubectl -n gitea get pods showing a single healthy gitea pod](docs-images/03-gitea-pod.png)

- Docker Desktop (Apple Silicon build), running, with ≥4 CPUs / 6GB RAM allocated
- `kind`, `kubectl`, `helm`, `git`, `argocd` CLI, `envsubst` (`brew install gettext`)
- Add to `/etc/hosts`:
  ```
  127.0.0.1 argocd.lab.local gitea.lab.local whoami.lab.local podinfo.lab.local
  ```
  (add `grafana.lab.local` too, later, only if you follow §6's optional
  third-app example)
  **Every one of these hosts must be accessed with `:8080` in the URL**
  (e.g. `http://argocd.lab.local:8080`, `http://gitea.lab.local:8080`) — the kind
  config maps host port 8080 to the ingress controller's port 80, not port 80 itself.
  Plain `http://argocd.lab.local` (implying port 80) will time out.
  - If `.local` hostnames won't resolve on macOS even after editing `/etc/hosts`
    (mDNS/Bonjour sometimes intercepts the `.local` TLD before it falls through to
    `/etc/hosts`), flush DNS: `sudo dscacheutil -flushcache && sudo killall -HUP mDNSResponder`

## 4. Run order

```bash
./scripts/01-create-cluster.sh        # kind cluster + ingress-nginx
./scripts/02-install-argocd.sh        # ArgoCD via Helm, ingress exposed
./scripts/03-install-gitea.sh         # Gitea via Helm, ingress exposed
./scripts/04-init-gitea-repo.sh       # creates gitops-admin/gitops-repo, pushes apps/ + argocd-apps/
./scripts/05-bootstrap-argocd-apps.sh # registers repo creds + applies the root app-of-apps
```

Script 05 applies **only** the `root` Application. ArgoCD then pulls
`argocd-apps/` from Gitea itself and creates `demo-plain-yaml` and
`demo-helm-podinfo` from the files it finds there — nobody runs a second
`kubectl apply` for those two. This is the pattern to reach for when
onboarding is meant to be self-service: a new team adds a file under
`argocd-apps/`, opens a PR, and their app exists the moment it merges,
without ever touching your cluster credentials.

**Prefer direct Application management instead** (smaller footprint, one
maintainer, no self-service onboarding needed)? Run
`./scripts/05-bootstrap-argocd-apps-direct.sh` in place of script 05 — not
alongside it — and see §6's "Decision guide" for the full tradeoff. Both
scripts are kept in this repo; use one or the other, not both.

Verify:
```bash
argocd login argocd.lab.local:8080 --insecure \
  --username admin --password "$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)"
argocd app list
curl -H 'Host: whoami.lab.local' http://127.0.0.1:8080/
curl -H 'Host: podinfo.lab.local' http://127.0.0.1:8080/
```

Expected state at this point — both apps plus `root` itself, all `Synced`/`Healthy`:

![kubectl get application -n argocd showing all three apps Synced and Healthy](docs-images/04-kubectl-app-list.png)

Same thing in the ArgoCD UI (`http://argocd.lab.local:8080`):

![ArgoCD UI showing demo-plain-yaml, demo-helm-podinfo, and root all green](docs-images/01-argocd-ui-apps.png)

### 4a. Switching an already-running instance between the two modes

**From direct management to app-of-apps** (adopting self-service onboarding
on a cluster that's already running the two apps directly):

```bash
# 1. Push argocd-apps/ (now git-tracked) to Gitea
./scripts/04-init-gitea-repo.sh

# 2. Apply the root Application -- it will "adopt" the existing
#    demo-plain-yaml / demo-helm-podinfo apps, since their specs already
#    match what's in Git. This is idempotent, nothing gets recreated.
export GITEA_REPO_URL="http://gitea-http.gitea.svc.cluster.local:3000/gitops-admin/gitops-repo.git"
envsubst < argocd-apps/root-app-of-apps.yaml | kubectl apply -f -

# 3. Confirm root shows up and both apps are still Synced/Healthy
argocd app list
```

**From app-of-apps back to direct management** (if you decide you don't need
self-service onboarding after all):

```bash
# 1. Apply both child Applications directly first, so they're never orphaned
export GITEA_REPO_URL="http://gitea-http.gitea.svc.cluster.local:3000/gitops-admin/gitops-repo.git"
for f in argocd-apps/app-*.yaml; do
  envsubst < "${f}" | kubectl apply -f -
done

# 2. Delete root WITHOUT cascading -- removes only the root Application
#    object, not the child apps it was managing
kubectl -n argocd delete application root --cascade=orphan

# 3. Confirm both apps are still Synced/Healthy and root is gone
argocd app list
```

`--cascade=orphan` is the important flag in the second direction — a plain
`kubectl delete application root` would prune every resource `root` was
managing, including the two demo apps and everything underneath them.

## 5. The update flow (Helm chart upgrade via GitOps)

`scripts/06-update-demo.sh` demonstrates the core GitOps promise on the
**Helm-based** app — an update is a git commit, not a cluster operation:

1. Clones `gitops-repo` from Gitea
2. Edits `apps/helm-app/values.yaml`: `replicaCount: 1 → 3`, changes the podinfo UI
   message (the visible proof of the new rollout — `ui.color` is also set in
   values.yaml, but in practice the podinfo UI doesn't render it prominently
   enough to be a reliable visual cue; the message text is what to look at)
3. Bumps `targetRevision` in `argocd-apps/app-helm.yaml` from chart `6.7.1 → 6.8.0`
   (an actual Helm chart version upgrade, not just a values change) — this
   lives in Git too, because `root` reads `argocd-apps/` from Gitea and
   applies it for us
4. Commits and pushes to Gitea
5. Either waits for ArgoCD's poll interval (60s in this lab; ArgoCD's own default is
   180s) or forces it: `argocd app sync demo-helm-podinfo`
6. `argocd app wait` blocks until healthy, then shows the new pod count/state

This is the pattern for **any** future change to either app, or to which
chart version/repo an app points at: edit the file in `gitops-repo/`, commit,
push. Never `kubectl edit`, never `helm upgrade` by hand against the cluster.

> If you're running the direct-management alternative
> (`05-bootstrap-argocd-apps-direct.sh`) instead of app-of-apps, step 3 above
> would need to be a `kubectl apply` against the live `Application` object
> rather than a commit — nothing would be reading `argocd-apps/app-helm.yaml`
> from Git in that mode. See §6.

### 5a. The same flow on the plain-YAML app

`scripts/06b-update-demo-plain-yaml.sh` is the same idea applied to
`demo-plain-yaml` — worth having as its own script because it proves the
GitOps loop isn't Helm-specific; a bare Deployment manifest gets the exact
same treatment:

1. Clones `gitops-repo` from Gitea
2. Edits `apps/plain-yaml-app/deployment.yaml`: `replicas: 2 → 4` — a plain
   Kubernetes manifest, no chart, no values file, no multi-source Application
3. Commits and pushes to Gitea
4. Either waits for the poll interval or forces it: `argocd app sync demo-plain-yaml`
5. `traefik/whoami` echoes back its own pod hostname on every request, so
   curling it a few times shows requests landing on different pods — a
   quick visible "it actually scaled" signal, same role `ui.message` plays
   for podinfo:
   ```bash
   curl -H 'Host: whoami.lab.local' http://127.0.0.1:8080/ | grep Hostname
   ```

Run it directly, or do it by hand the same way as §5b below, just editing
`apps/plain-yaml-app/deployment.yaml` instead of a Helm values file.

### 5b. Plain `git commit` workflow (no wrapper script)

Run once to get a persistent local clone with stored credentials:

```bash
./scripts/07-clone-repo-for-manual-edits.sh          # clones to ~/gitops-repo by default
```

From then on, updating a Helm value is just normal git:

```bash
cd ~/gitops-repo
vim apps/helm-app/values.yaml       # e.g. bump replicaCount, change ui.message
git add -A
git commit -m "podinfo: scale to 3 replicas"
git push
```

ArgoCD's `automated: selfHeal: true` policy picks this up on its next poll
(60s in this lab), or force it immediately:

```bash
argocd app sync demo-helm-podinfo
```

To bump the chart version itself (not just values), edit
`argocd-apps/app-helm.yaml`'s `targetRevision` in the same clone and commit/push the
same way — `root` will pick up the change and re-apply that Application spec.

### 5c. Narrating the wait, live

The poll interval means there's a visible gap between `git push` and the cluster
changing. Rather than hiding it, narrate it — it's the whole point of the demo:

```
1. [terminal] git push origin main
   "That's it. No kubectl, no helm upgrade. That commit is the entire
    deploy action from here."

2. [browser, refresh podinfo.lab.local:8080]
   "Still showing the old state -- v1, 1 replica. That's expected: ArgoCD
    hasn't seen the commit yet, it's on a poll cycle."

3. [terminal] kubectl -n demo-helm-podinfo get pods -w
   "Watching pods live. When ArgoCD's repo-server re-clones Gitea and
    the application-controller diffs it against the cluster, you'll see
    new pods appear right here -- nobody touched kubectl to make that
    happen."

4. [wait -- fill with the why]
   "This is polling, not a webhook -- by default every 3 minutes (1
    minute in this lab, see the note below). In prod on GitHub you'd
    wire a webhook and this would be near-instant. Here, self-heal and
    drift detection matter more than speed: if I `kubectl edit` this
    deployment right now by hand, ArgoCD will revert it, same as it's
    about to apply this change."

5. [pods scale, browser shows new state]
   "There it is -- new pods scheduled, deployment scaled, and the UI
    message updates. Git was the only thing that changed."
```

> **Tuning the poll interval**: default ArgoCD reconciliation polls Git every
> 180s (`timeout.reconciliation` in the `argocd-cm` ConfigMap). This lab sets it
> to `60s` (see `02-install-argocd.sh`) so the demo doesn't drag — see §6 for the
> tradeoff (more `repo-server` load) and how to change it on a running instance.

### 5d. Proving self-heal reverted a manual change (not a poll, not luck)

`selfHeal: true` (set on every Application in this lab) means a direct
`kubectl` edit against a resource ArgoCD manages gets silently reverted —
that's the whole pitch for drift detection. It's worth being able to prove
*that's actually what happened*, rather than just "the replica count is
back to what I expected," which could just as easily be explained by
coincidence or a stale terminal. Three layers of evidence, cheapest first:

**1. Kubernetes events — the plainest signal.** Scale a Deployment manually
against the grain of what's in Git:

```bash
kubectl -n demo-plain-yaml scale deployment whoami --replicas=6
kubectl get events -n demo-plain-yaml --sort-by='.lastTimestamp'
```

Within the poll interval you'll see both halves of the story back to back:

```
Scaled up replica set whoami-xxxxx from 4 to 6     <- your kubectl command
Scaled down replica set whoami-xxxxx from 6 to 4   <- ArgoCD self-heal
```

**2. ArgoCD's own operation record.** Confirms ArgoCD itself ran a sync
around that same timestamp, not just that the replica count happened to
settle back down:

```bash
argocd app get demo-plain-yaml
# or, for a scriptable timestamp:
kubectl get application demo-plain-yaml -n argocd \
  -o jsonpath='{.status.operationState.phase}  {.status.operationState.finishedAt}{"\n"}'
```

**3. The application-controller's logs — the actual smoking gun.** Events
and operation timestamps are circumstantial; this line is ArgoCD explicitly
recording *why* it synced:

```bash
kubectl -n argocd logs argocd-application-controller-0 --tail=500 \
  | grep -A2 "SelfHealAttemptsCount:1"
```

`SelfHealAttemptsCount:1` on the `SyncOperation` is the tell — it's ArgoCD
distinguishing "I synced because drift was detected" from a scheduled poll
sync or a manual `argocd app sync`. Followed a few lines later by
`deployment.apps/whoami configured` and `successfully synced (all tasks
run)`, which is the revert actually landing.

All three layers should point at the same few-second window. If they don't
— e.g. the controller log shows no `SelfHealAttemptsCount:1` around when
the replica count changed back — something other than self-heal reverted
it (a second `kubectl` command, a CI job, another person), which is
exactly the kind of gap this technique is for catching.

## 6. Why ArgoCD (and where it costs you)

**Pros**
- **Declarative reconciliation with drift detection**: ArgoCD continuously diffs live
  state vs Git and can self-heal automatically — manual `kubectl edit` gets reverted,
  which is a feature, not a bug, for change control.
- **App-of-apps composability** (used in this lab): the `root` Application pattern
  means onboarding a new app is a PR, not a new pipeline job — the actual reason
  this lab defaults to it, since the target scenario is many teams landing many
  apps into a shared cluster.
- **First-class Helm + Kustomize + plain-YAML support in one tool**, including
  multi-source Applications (as used for `demo-helm-podinfo`, mixing an external Helm
  repo with values tracked in your own Git).
- **UI + CLI + API parity**, RBAC, SSO integrations, and a mature audit trail of every
  sync — useful for the Kyverno-policy-compliance requirement in enterprise/OpenShift
  contexts.
- **Multi-cluster** from one control plane (relevant if this pattern scales to RHACM-managed
  clusters later).

### Decision guide: app-of-apps vs. direct Application management

Both approaches use the exact same ArgoCD `Application` CRD. The only
question is **who creates and owns the `Application` objects themselves**:

- **App-of-apps (what this lab defaults to)**: a parent `Application`
  (`root`) watches a directory in Git, and each file in that directory is
  itself an `Application` definition. Adding, changing, or removing an app
  becomes a Git commit instead of a `kubectl` command, because ArgoCD applies
  those `Application` objects for you.
- **Direct management (kept as a documented, scripted alternative)**: you
  (or your platform team) `kubectl apply` each `Application` object by hand,
  once, outside of Git. ArgoCD then only watches *inside* each app for the
  resources that app defines (Deployments, Helm values, etc.).

|                                   | App-of-apps                                         | Direct management                          |
|-----------------------------------|------------------------------------------------------|---------------------------------------------|
| **Adding a new app**              | A pull request; no cluster access needed              | Someone with `kubectl` access runs a command |
| **Who can add an app**            | Anyone with repo write access / PR rights             | Whoever holds cluster credentials            |
| **Audit trail for "who added X"** | Git blame — permanent, reviewable, PR-linked          | Your shell history / bastion logs            |
| **Templating risk**               | Real: any `$VAR` in an `Application` manifest must be fully resolved *before* commit, since ArgoCD reads Git manifests byte-for-byte and never expands shell variables | None — you control substitution at apply-time |
| **Blast radius of a mistake**     | A bad commit to the parent directory can affect every child app at once | One `kubectl apply`, one app                 |
| **Number of apps it suits**       | Dozens to hundreds — nobody can track that by hand    | A handful — you personally can keep track    |
| **Number of teams/consumers**     | Multiple teams who shouldn't need your `kubectl` access to ship | One team (you)                     |
| **Governance needed**             | Usually paired with `AppProject`s + policy (Kyverno/OPA) so a rogue commit can't touch someone else's namespace | Minimal          |
| **Extra moving parts**            | One more Application (`root`) that itself can go out of sync, need debugging, get its own RBAC | None |
| **Best modern alternative**       | `ApplicationSet` with a Git-directory or cluster generator — same self-service benefit, less footgun than hand-rolled app-of-apps | — |

**Concrete scenarios:**

- *"I'm a platform engineer, and multiple product teams each ship their own
  services into a shared cluster, and I don't want to be a `kubectl apply`
  bottleneck for every one of them."*
  → **App-of-apps (or `ApplicationSet`).** This is this lab's actual target
  scenario. Each team gets a directory or repo; onboarding a new service is a
  PR against their own path, reviewed and merged without ever touching your
  cluster credentials.
- *"I need every environment (dev/staging/prod) to have the same set of
  apps, and I want a one-line change to roll a new app out everywhere."*
  → **`ApplicationSet`** specifically — a cluster or Git-directory generator
  fans one template out across many destinations, which hand-rolled
  app-of-apps doesn't do cleanly on its own.
- *"I'm running a small lab or a single team's cluster, 2–3 apps, one
  maintainer."*
  → **Direct management** (`05-bootstrap-argocd-apps-direct.sh`). Nobody else
  needs to add an app; the extra `root` layer would only add a failure mode
  (see the gotchas below) without buying anything for a footprint this small.
- *"I have exactly one app, and I'm not sure if it'll ever need a sibling."*
  → **Direct management** to start. Introduce app-of-apps when a second real
  team or app actually shows up, not preemptively — §4a's migration steps
  cover moving either direction later.

**Gotchas specific to app-of-apps** (both were hit while building this lab,
both are avoided by the scripts here, but worth knowing if you extend this
pattern yourself):

1. **Templating must resolve before the commit, not at apply-time.**
   Application manifests read by ArgoCD *from Git* are applied byte-for-byte
   — ArgoCD never expands shell placeholders. Any `$VAR` (like a Gitea repo
   URL) has to be fully resolved *before* it lands in the repo. Miss that and
   you get manifests silently committed with a literal `${GITEA_REPO_URL}`
   string that ArgoCD then tries to clone as a repo name. `scripts/
   04-init-gitea-repo.sh` runs `envsubst` on every file under `argocd-apps/`
   before committing, specifically to avoid this.
2. **Don't write explicit default values into a Git-tracked Application
   spec.** Something like `directory.recurse: false` causes a permanent
   phantom diff, because Kubernetes' `omitempty` drops default-valued fields
   server-side on write — so the live object never matches what's in Git,
   and `root` sits `OutOfSync` forever even though nothing is actually wrong.
   `root-app-of-apps.yaml` in this repo deliberately omits any field left at
   its default.

### Adding a third app, based on a Helm chart

This repo ships a ready-to-use example under **`examples/grafana-third-app/`**
(`values.yaml` + `app-grafana.yaml`, using the public `grafana/grafana` Helm
chart) — deliberately kept *out* of `gitops-repo/` and `argocd-apps/` so a
fresh bootstrap (§4) only ever brings up the original two apps. Copy it in
when you want to see app-of-apps onboard a new app live:

```bash
cd ~/gitops-repo
mkdir -p apps/grafana-app
cp /path/to/kind-demo-argocd/examples/grafana-third-app/values.yaml apps/grafana-app/
cp /path/to/kind-demo-argocd/examples/grafana-third-app/app-grafana.yaml argocd-apps/
git add -A && git commit -m "add grafana as third app" && git push
```

`root`'s next poll (or `argocd app sync root`) creates `demo-helm-grafana`
automatically — no `kubectl apply` involved. Access it at
`http://grafana.lab.local:8080` (add `grafana.lab.local` to `/etc/hosts`
first) — login `admin` / whatever `adminPassword` is set to in `values.yaml`.

**This is also where the app-of-apps gotchas in §6 showed up for real** the
first time this example was used, worth knowing before you add an app of
your own:

- The Application manifest was hand-copied straight into an already-cloned
  `~/gitops-repo` rather than run through `04-init-gitea-repo.sh`'s
  `envsubst` step — so it needs the real Gitea URL baked in directly (as
  `examples/grafana-third-app/app-grafana.yaml` already does), not a
  `${GITEA_REPO_URL}` placeholder. Committing the placeholder as a literal
  string produces `Failed to load target state: ... failed to get git
  client for repo ${GITEA_REPO_URL}` — same error as the original bug in §6,
  just triggered by hand-editing instead of a script bug.
- Fixing that in place, after the fact, needs `sed` to replace the
  placeholder in the committed file — and on macOS zsh, wrap the whole
  expression in **single quotes**, not double quotes with an escaped `\$`.
  Double-quoted `"\${GITEA_REPO_URL}"` can trip zsh into a `bad substitution`
  error; single-quoted `'${GITEA_REPO_URL}'` passes the literal string to
  `sed` without the shell touching it at all:
  ```bash
  sed -i.bak 's|${GITEA_REPO_URL}|http://gitea-http.gitea.svc.cluster.local:3000/gitops-admin/gitops-repo.git|' \
    argocd-apps/app-grafana.yaml
  rm -f argocd-apps/app-grafana.yaml.bak
  git add -A && git commit -m "fix: resolve GITEA_REPO_URL placeholder" && git push
  ```

**To add a different chart of your own**, same shape:

1. **Add the values file** to the git-tracked application source:
   ```bash
   mkdir -p gitops-repo/apps/third-app
   cat > gitops-repo/apps/third-app/values.yaml <<'EOF'
   replicaCount: 1
   # whatever values your chosen chart exposes
   EOF
   ```

2. **Add an Application manifest** under `argocd-apps/` — this one *is*
   git-tracked, since `root` reads everything in this directory:
   ```bash
   cat > argocd-apps/app-third.yaml <<'EOF'
   apiVersion: argoproj.io/v1alpha1
   kind: Application
   metadata:
     name: demo-helm-third
     namespace: argocd
     finalizers:
       - resources-finalizer.argocd.argoproj.io   # cascade-delete on removal, see "Removing an app" below
   spec:
     project: default
     sources:
       - repoURL: https://charts.example.com/    # the chart's own Helm repo
         chart: some-chart
         targetRevision: "1.2.3"
         helm:
           valueFiles:
             - $values/apps/third-app/values.yaml
       - repoURL: http://gitea-http.gitea.svc.cluster.local:3000/gitops-admin/gitops-repo.git
         targetRevision: main
         ref: values
     destination:
       server: https://kubernetes.default.svc
       namespace: demo-helm-third
     syncPolicy:
       automated:
         prune: true
         selfHeal: true
       syncOptions:
         - CreateNamespace=true
   EOF
   ```

   > Note this uses the real, resolved Gitea URL directly rather than a
   > `${GITEA_REPO_URL}` placeholder, for exactly the reason demonstrated
   > above with Grafana. That placeholder only gets resolved automatically
   > when a file passes through `04-init-gitea-repo.sh`'s `envsubst` step —
   > if you're hand-adding a file straight into an already-cloned repo (as
   > this walkthrough does), bake in the real value or it goes into Git as a
   > literal, uninterpreted string.

3. **Commit and push both files** (reuse script 04's `envsubst` logic if
   scripting this, or just commit from your `~/gitops-repo` clone from
   script 07 — but note `argocd-apps/` isn't part of that clone by default,
   so either add it there too or push via script 04):
   ```bash
   cd ~/gitops-repo
   mkdir -p apps/third-app
   cp /path/to/values.yaml apps/third-app/
   git add -A && git commit -m "add third app" && git push
   ```

4. **That's it.** `root`'s next poll (or `argocd app sync root`) picks up
   the new file under `argocd-apps/` and creates `demo-helm-third`
   automatically — no `kubectl apply` for the new Application itself. This
   is the entire point of app-of-apps: step 4 doesn't exist as a manual step.

**If you're using the direct-management alternative instead**, step 4 above
becomes a manual `envsubst < argocd-apps/app-third.yaml | kubectl apply -f -`
— see script `05-bootstrap-argocd-apps-direct.sh` for the equivalent pattern.

**Cons / costs**
- **Bootstrap chicken-and-egg**: ArgoCD itself, and Gitea, can't practically be installed
  by ArgoCD on day zero (this demo installs both by imperative Helm and only GitOps-ifies
  the *application* layer afterward). Fully GitOps-ing the platform layer needs a
  separate bootstrap cluster or a documented manual step — it's never fully turtles-all-
  the-way-down.
- **Poll latency vs webhooks**: default reconciliation is poll-based (3 min); real
  responsiveness needs a webhook from Gitea to ArgoCD, which is another moving part to
  secure and maintain.
- **Secret management is bolted on, not native**: ArgoCD doesn't manage secrets itself;
  you still need Sealed Secrets / External Secrets Operator / SOPS, which is extra
  tooling and another failure surface.
- **App-of-apps sprawl**: at scale, hundreds of Application CRs and ApplicationSets
  become their own thing to govern — you end up needing policy (Kyverno again) just to
  keep Application specs sane. Worth planning for from the start if this lab's target
  scenario (many teams, many apps) is really where you're headed.
- **Sync-wave and hook ordering** for anything with real dependency graphs (DB migration
  before app rollout, etc.) is workable but noticeably more fiddly than a linear CI/CD
  pipeline step.
- **Resource overhead**: repo-server, application-controller, redis, dex, notifications
  controller — non-trivial for a laptop-scale kind lab (this is why the values files here
  keep things minimal and skip HA-mode components).

### Removing an app

The reverse of "adding a third app" isn't quite symmetric, and the asymmetry
is worth knowing before you rely on it.

Deleting `argocd-apps/app-grafana.yaml` from Git, committing, and pushing is
enough to make `root` prune the `demo-helm-grafana` **Application object** —
`root`'s `syncPolicy.automated.prune: true` removes anything under
`argocd-apps/` that no longer exists in Git. But pruning the Application
object only deletes *that object*. Whether it also deletes the Deployment,
Service, namespace, etc. it was managing depends on whether the Application
carries a `resources-finalizer.argocd.argoproj.io` finalizer:

- **Without the finalizer** (the state this repo was in before this section):
  deleting the Application orphans everything underneath it — the Grafana
  pod keeps running, unmanaged, until someone notices and cleans it up by
  hand.
- **With the finalizer** (added to every `Application` manifest this repo
  ships, including `examples/grafana-third-app/app-grafana.yaml`): deleting
  the Application cascades and cleans up everything it created, same as
  ArgoCD's UI "Delete" button with "cascade" ticked.

To remove Grafana (or any app) cleanly:

```bash
cd ~/gitops-repo
git rm -r apps/grafana-app argocd-apps/app-grafana.yaml
git commit -m "remove grafana"
git push
```

`root`'s next poll (or `argocd app sync root`) prunes `demo-helm-grafana`,
and because the finalizer is present, everything it created inside the
`demo-helm-grafana` namespace goes with it. Confirm with:

```bash
argocd app list                                    # demo-helm-grafana gone
kubectl get all -n demo-helm-grafana                # empty
```

**The namespace itself will still be there.** ArgoCD deliberately never
prunes a namespace it created via the `CreateNamespace=true` sync option,
finalizer or not — deleting a namespace is treated as too destructive to
automate implicitly, so it cleans up everything *inside* it and stops short
of the namespace object itself. Remove it by hand:

```bash
kubectl delete namespace demo-helm-grafana
```

**If you're removing an app that predates the finalizer being added** (as was
briefly true for this lab's own Grafana example), patch the live Application
once, by hand, before deleting it from Git — otherwise the first deletion
will orphan its resources regardless of what the manifest says going forward:

```bash
kubectl -n argocd patch application demo-helm-grafana --type merge \
  -p '{"metadata":{"finalizers":["resources-finalizer.argocd.argoproj.io"]}}'
```

## 7. Cleanup

```bash
kind delete cluster --name kind-demo-argocd
```

All Gitea/ArgoCD state lives inside the kind cluster's containers — deleting the cluster
removes everything, no external cleanup needed.

---

## Postscript: porting this to OpenShift + GitHub.com

What changes moving from this kind/Gitea lab to an enterprise OpenShift cluster with
GitHub.com as the source of truth — same pattern, different plumbing.

### ArgoCD install
- You don't Helm-install ArgoCD yourself. Install the **Red Hat OpenShift GitOps
  Operator** (OperatorHub, or subscribed via an OLM `Subscription` manifest if you're
  bootstrapping the operator itself through GitOps too). This gives you a
  cluster-scoped `openshift-gitops` ArgoCD instance in the `openshift-gitops` namespace,
  plus a pre-wired `openshift-gitops-server` Route, SSO integration with the OpenShift
  OAuth server, and default RBAC tied into OpenShift groups — no manual
  `server.insecure`/ingress values needed, the Operator gives you a Route with TLS
  edge-termination out of the box.
- For multiple teams/tenants, the Operator supports additional `ArgoCD` CRs
  (multi-instance) rather than the single-instance-per-cluster model this lab uses.

### Gitea → GitHub.com
- Drop `03-install-gitea.sh` and `04-init-gitea-repo.sh` entirely. The repo already
  exists on GitHub; no in-cluster git server to run.
- Auth changes from Gitea basic-auth-in-URL to a GitHub **fine-grained PAT** or, better
  at enterprise scale, a **GitHub App** registered against your org (avoids the
  token-tied-to-a-person problem and gives you higher API rate limits for many
  Applications polling the same repo).
- Register credentials the same conceptual way, but as an ArgoCD repo-creds Secret
  labelled `argocd.argoproj.io/secret-type: repo-creds` with `url:
  https://github.com/your-org/gitops-repo.git`, `username: <bot-or-app-slug>`,
  `password: <PAT-or-app-installation-token>` — or reference an
  `ExternalSecret`/`SealedSecret` if that's already how you manage credentials, since
  ArgoCD itself still doesn't do secret management natively (see §6 cons).
- **Webhooks become realistic**: GitHub.com can reach an OpenShift Route directly, so
  swap the 3-minute poll for a GitHub webhook → `openshift-gitops-server`'s
  `/api/webhook` endpoint, giving near-instant sync instead of poll latency.
- **App-of-apps scales further with `ApplicationSet`**: with real multi-team
  usage (this lab's actual target scenario), swap the hand-rolled `root`
  Application for an `ApplicationSet` using a Git-directory generator over
  each team's folder, or a matrix generator combining teams × environments —
  same self-service onboarding, better suited to dozens of teams than a
  single hand-maintained `root`.

### Application manifests (`argocd-apps/*.yaml`)
- `repoURL` changes from the in-cluster Gitea Service DNS
  (`gitea-http.gitea.svc.cluster.local`) to `https://github.com/your-org/gitops-repo.git`.
- `destination.server` for in-cluster apps stays `https://kubernetes.default.svc`; for
  multi-cluster/RHACM-managed remote clusters you'd instead register each managed
  cluster with ArgoCD (`argocd cluster add`) and point `destination.server`/`name` at
  the specific managed cluster's registered context.
- Add `project: <team-project>` (an ArgoCD `AppProject`) instead of `default` — in a
  shared OpenShift cluster you'll want `AppProject`s scoping which repos/destinations/
  resource kinds each team's Applications are allowed to touch, enforced alongside your
  Kyverno policies rather than instead of them. This is exactly where app-of-apps
  needs governance it doesn't provide on its own — see §6 cons.

### Namespaces and SCCs
- `demo-plain-yaml`/`demo-helm-podinfo` namespaces need OpenShift `Project` creation
  (via `CreateNamespace=true` sync option still works, but the resulting namespace
  won't have your Barclays-pattern labels/annotations unless templated in — consider an
  ArgoCD `ApplicationSet` generator or a Kustomize base that stamps required
  labels/quotas on every namespace it creates).
- Container images/workloads (like `traefik/whoami` or `podinfo`) will need to run
  under OpenShift's restricted-v2 SCC — no hardcoded `runAsUser`, no privileged ports;
  both example images here already run as non-root on an unprivileged port, so they
  pass unmodified, but any real chart you bring in should be checked against the
  restricted SCC before it lands in the GitOps repo.

### Ingress → Route
- `Ingress` resources become OpenShift `Route`s (or you keep `Ingress` if the cluster
  has an ingress-to-route translator enabled) — the podinfo/whoami example manifests
  would need a `Route` object instead of the `networking.k8s.io/v1 Ingress` used here.

### Net effect
The GitOps *shape* — Git as source of truth, ArgoCD reconciling, no direct `kubectl
apply`/`helm upgrade` against the cluster — is unchanged. What moves is: who installs
ArgoCD (Operator vs Helm), where the repo lives and how it's authenticated (GitHub App
vs Gitea basic auth), how fast changes propagate (webhook vs poll), how apps get
onboarded at scale (`ApplicationSet` over hand-rolled app-of-apps), and the extra
governance layer (`AppProject`s, SCCs, Kyverno) that a shared enterprise OpenShift
cluster needs but a single-tenant kind lab doesn't.
