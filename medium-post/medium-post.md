*Screenshots below are from the actual lab, taken while writing this.*

---

# I Broke My Own GitOps Demo Three Times Before It Taught Me Anything

## Building a local kind + ArgoCD + Gitea lab on an M3 Mac — and why every failure was more instructive than a clean run would have been

If you want to actually understand GitOps rather than nod along to the diagram,
build a version you can break on purpose. That's what this was: a fully local
loop — kind cluster, ArgoCD, Gitea, two example apps (one plain YAML, one Helm
chart) — running entirely in Docker Desktop on an M3 MacBook Pro. No cloud
account, no shared cluster, no consequences.

It didn't work first time. It didn't work second time either. Here's what broke,
what it taught me, and the end state: a repeatable lab you can stand up in five
scripts.

![ArgoCD showing demo-plain-yaml, demo-helm-podinfo, and root all Healthy and Synced](images/01-argocd-ui-apps.png)
*`root` at the top, both demo apps underneath, everything green. (Grafana
shows up later in this post as a third-app example — added, then removed
once it had proven the point — so it's not one of the three above.)*

## The shape of it

Git is the only place you make a change. Nothing is ever `kubectl apply`'d or
`helm upgrade`'d directly against the cluster for the application layer — you
commit to Gitea, ArgoCD notices, and ArgoCD reconciles the cluster to match.

![Local GitOps loop: kind + ArgoCD + Gitea](images/kind-demo-argocd-flow.png)

The stack, top to bottom:

- **kind** — a 3-node Kubernetes cluster (1 control-plane, 2 workers) in Docker
- **ingress-nginx** — routes `*.lab.local` traffic in from the host
- **Gitea** — the git server; single source of truth for every app, including
  which apps exist
- **ArgoCD** — watches Gitea, diffs against the live cluster, reconciles
- Three example apps: `demo-plain-yaml` (a bare Deployment/Service/Ingress),
  `demo-helm-podinfo` (a Helm chart pulled from a public repo, with values
  tracked in Gitea via ArgoCD's multi-source Applications), and
  `demo-helm-grafana` (added later, as a concrete example of onboarding a
  new app — more on that below)

The whole thing bootstraps as an **app-of-apps**: one `root` Application in
ArgoCD watches a directory in Gitea, and every file in that directory is
itself an `Application` definition that ArgoCD applies for you. Add a new
app, and the only action is a commit — no `kubectl` involved. That's the
right call here because the lab is a stand-in for a real target scenario:
several teams shipping their own services into a shared cluster, where
nobody should need to queue behind a platform engineer running `kubectl
apply` on their behalf. (If your actual footprint is smaller — one
maintainer, a handful of apps — there's a simpler alternative worth knowing
about; it's covered at the end.)

## Break #1: DNS that wasn't actually DNS

First real snag, and it happened before I'd touched a single YAML file:

```
% ping argocd.lab.local
ping: cannot resolve argocd.lab.local: Unknown host
```

`/etc/hosts` had the entry. Ping still failed. Turned out macOS's mDNS/Bonjour
resolver intercepts anything ending in `.local` *before* it falls through to
`/etc/hosts` — a `.local` hostname isn't guaranteed to behave like a normal
static host entry on a Mac, DNS cache or not. A `dscacheutil -flushcache` +
`killall -HUP mDNSResponder` cleared it, and ping started resolving to
`127.0.0.1` immediately.

Second layer of the same bug: once DNS worked, the browser *still* timed out.
The kind cluster maps host port **8080** → the ingress controller's port 80 —
not port 80 itself. `http://argocd.lab.local` (implying port 80) will sit there
and time out forever; you need `http://argocd.lab.local:8080` explicitly. Easy
to miss, because `curl -H "Host: argocd.lab.local" http://127.0.0.1:8080/`
worked the entire time — which is exactly how I confirmed the cluster itself
was healthy and the problem was purely DNS/port on the client side, not the
stack.

![ArgoCD's login screen loading at argocd.lab.local:8080](images/02-argocd-login.png)
*Once DNS and the port were sorted, this loaded first try.*

## Break #2: Broadcom quietly broke half of Bitnami's Helm charts

Installing Gitea via Helm should be one command. Instead:

```
Error: execution error at (gitea/templates/gitea/deployment.yaml:33:28):
Only one of postgresql or postgresql-ha can be enabled at the same time.
```

Fixable — the chart defaults `postgresql-ha.enabled` to `true` *alongside*
`postgresql.enabled`, so my values file needed to explicitly disable the HA
variant too. One line.

The real problem showed up right after:

```
Failed to pull image "docker.io/bitnami/postgresql:16.3.0-debian-12-r23":
not found
```

This is a known, and genuinely disruptive, 2025 change: Broadcom moved most
non-hardened Bitnami image tags off the free `docker.io/bitnami/*` namespace
and behind a paid catalogue. Charts pinned to older Bitnami tags — which is a
huge fraction of the Helm ecosystem, since Bitnami subcharts are everywhere —
started 404ing on pull with zero warning, mid-2025, for anyone not already on
the newer image set.

For a single-user demo git server, the fix was simpler than chasing the right
image tag: drop the Bitnami Postgres and Redis subcharts entirely and run
Gitea on SQLite plus in-memory cache/queue. No HA needed for a lab, no more
Bitnami dependency, and startup time dropped from "waiting on two extra
StatefulSets" to "just the one pod."

![kubectl -n gitea get pods showing a single healthy gitea pod, no Postgres or Redis](images/03-gitea-pod.png)
*One pod. No `gitea-postgresql-0`, no `gitea-redis-cluster-*` — the whole
reason this section exists.*

## Break #3: the placeholder that silently lied to me

This one was subtler and entirely self-inflicted. The app-of-apps pattern
needs a repo URL baked into several `Application` manifests. I templated it as
`${GITEA_REPO_URL}` and ran it through `envsubst` — once, when applying the
*root* Application directly with `kubectl apply`.

Except the two *child* Applications (the actual demo apps) don't get applied
by me — they live as files inside the Git repo, and ArgoCD reads them straight
from Gitea. ArgoCD does not expand shell variables. It applies YAML
byte-for-byte. So the child manifests got pushed to Git with the literal
string `${GITEA_REPO_URL}` sitting in `spec.source.repoURL`, and ArgoCD dutifully
tried to clone a git repo named `${GITEA_REPO_URL}`:

```
Failed to load target state: failed to generate manifest for source 1 of 2:
rpc error: code = Unknown desc = failed to get git client for repo ${GITEA_REPO_URL}
```

The fix: run `envsubst` on every `Application` manifest *before* committing
them to Git, not just the one I happened to apply by hand. Obvious in
hindsight — the moment a manifest's destination is "read by a controller from
Git," any templating has to be resolved before the commit, not at apply-time,
because there is no apply-time for that file anymore.

There was a second, quieter version of the same class of bug: one of the
`Application` specs explicitly set `directory.recurse: false` in Git. Since
`false` is the Go struct's zero value with `omitempty`, the Kubernetes API
server silently drops it on write — so the live object never matched what was
committed, and the parent `root` app sat `OutOfSync` forever even though
nothing was actually wrong. The fix was to stop setting defaults explicitly at
all: if a field's zero-value is the default, don't write it into Git, or your
diff will never close.

![kubectl get application -n argocd showing demo-helm-podinfo, demo-plain-yaml, and root all Synced and Healthy](images/04-kubectl-app-list.png)

## What app-of-apps actually costs you

App-of-apps looks free from the architecture diagram — one extra
`Application`, watching a folder. In practice it demands a specific kind of
discipline, and Break #3 above was only the first time it caught me out.

**It happened again**, later, adding Grafana as a third app — a real,
working example rather than a hypothetical. I hand-added the `Application`
manifest straight into an already-cloned repo, bypassing the script that
normally resolves the placeholder automatically, and committed it with
`${GITEA_REPO_URL}` still sitting there — the identical error as Break #3,
on cue, the moment a real hand-edit happened outside the script that guards
against it. Which is exactly the point: the gotcha isn't theoretical, it
recurs precisely where you'd predict, any time a git-tracked `Application`
gets edited by hand instead of through the templating step.

Fixing it live needed one more small lesson: the `sed` command to patch the
committed file has to be **single-quoted** on macOS zsh —
`'${GITEA_REPO_URL}'` — not double-quoted with an escaped `\$`, or zsh
throws its own unrelated `bad substitution` error before `sed` ever sees it.

**Removing an app isn't quite symmetric with adding one.** Deleting
Grafana's files from Git and letting `root` prune the `Application` object
cleaned up its Deployment and Service just fine, but left the namespace
itself sitting there, empty. Not a bug — ArgoCD deliberately never deletes a
namespace it auto-created, on the reasoning that deleting a namespace is too
big a blast radius to happen implicitly as a side effect of an unrelated
commit. Fair position, worth knowing before you assume "removed from Git"
means "fully gone from the cluster."

And one that had nothing to do with app-of-apps specifically, just my own
carelessness: the demo script bumps podinfo's chart version as part of the
update flow, and I picked `6.7.4` as the "next" version without checking it
against the real chart repo. It doesn't exist — the actual sequence jumps
`6.7.0 → 6.7.1 → 6.8.0`. ArgoCD came back with a plain, honest error
(`chart "podinfo" version "6.7.4" not found`), exactly the kind of failure
you want from infrastructure: loud, specific, instantly googleable, rather
than silently doing something else. Fixed by actually fetching the chart's
`index.yaml` instead of guessing at version numbers.

## The actual GitOps moment

None of the above is the interesting part, honestly. The interesting part is
what happens once it's all running and you make a change the *intended* way:

```bash
cd ~/gitops-repo
vim apps/helm-app/values.yaml   # replicaCount: 1 -> 3
git add -A && git commit -m "scale podinfo to 3 replicas"
git push
```

That's it. No `kubectl`, no `helm upgrade`, nothing touches the cluster
directly. ArgoCD's `application-controller` polls Gitea, sees the diff,
reconciles.

**Before** — 1 replica, original message:

![Podinfo UI showing v1, deployed via ArgoCD from Gitea, chart 6.7.1](images/05a-podinfo-v1.png)

**After** — 3 replicas, updated message, new pod name in "Served by":

![Podinfo UI showing v2 after the GitOps update, replicas increased to 3](images/05b-podinfo-v2.png)

This is the single most important pair of screenshots in the whole post; it's
the entire thesis in two images. (One honest note: I'd also set `ui.color` to
change on this update, expecting a background color shift as an extra visual
cue — it didn't actually render that way in podinfo's UI, so the message text
and the changed pod name are the real tells here, not the color.)

There's a real, visible gap between the `git push` and the cluster changing —
by default ArgoCD polls every 180 seconds (I dropped it to 60s for this lab
via `argocd-cm`'s `timeout.reconciliation`, purely so a live demo doesn't drag).
Rather than hide that gap, I lean into it on stage: push, refresh the browser
(nothing's changed yet), watch `kubectl get pods -w` in a second pane, and
narrate *why* it's polling and not instant — because in this lab there's no
webhook wired up, and because ArgoCD's `selfHeal` is doing something more
valuable than speed: if I `kubectl edit` that deployment by hand right now, in
the middle of the wait, ArgoCD reverts it. That's the pitch, made concrete
instead of asserted.

![kubectl get pods -n demo-helm-podinfo showing 3 pods Running after the update](images/06-pods-scaling.png)
*Three pods, none of them started by a `kubectl` command.*

## What ArgoCD buys you, and what it costs

Worth being honest about both sides, since the pitch decks only ever show one.

**What you get**: continuous drift detection and self-heal (a `kubectl edit`
gets reverted, which is the point, not a bug), an app-of-apps pattern that
turns "onboard a new service" into a pull request instead of a new pipeline
job — the reason this lab uses it, since the target scenario is several
teams landing apps, not one maintainer running two — first-class
Helm/Kustomize/plain-YAML support in one tool, and a real audit trail of
every sync.

**What it costs**: ArgoCD can't bootstrap itself — installing ArgoCD and your
git server is inescapably imperative, a chicken-and-egg problem no GitOps tool
fully escapes. Poll-based reconciliation by default means either living with
latency or standing up a webhook as another thing to secure. Secrets
management is bolted on, not native — you still need Sealed Secrets or an
External Secrets Operator. And at real scale, app-of-apps needs policy
engines like Kyverno just to keep hundreds of `Application` CRs sane — worth
planning for from day one if many teams landing many apps is really where
you're headed, not something to bolt on after the fact.

## Taking it to OpenShift + GitHub

The shape doesn't change moving this from a kind lab to an enterprise
OpenShift cluster with GitHub.com as the source of truth — what changes is
the plumbing:

![OpenShift GitOps + GitHub.com flow](images/openshift-github-gitops-flow.png)

- **ArgoCD install** becomes the Red Hat OpenShift GitOps Operator instead of
  a Helm chart — you get a Route with TLS and OpenShift OAuth SSO for free.
- **Gitea disappears entirely.** Auth moves from basic-auth-in-a-URL to a
  GitHub App or fine-grained PAT.
- **Polling becomes a webhook.** GitHub.com can reach an OpenShift Route
  directly, so the 60-second wait in this post's demo becomes near-instant in
  production.
- **`AppProject`s and SCCs** show up, because a shared enterprise cluster needs
  tenancy boundaries a single-tenant lab never has to think about.

The core idea travels unchanged: Git is the only place you make a change,
and a controller — whichever flavor — makes the cluster match it.

## Appendix: when direct Application management is the better fit

Everything above assumes app-of-apps, because that matches this lab's
actual target scenario. It's not the only valid way to run ArgoCD, and the
repo ships a documented, scripted alternative for anyone whose footprint
looks different: applying each `Application` object directly, once,
outside of Git.

The two look almost identical from the outside — same CRD, same ArgoCD,
same YAML shape. The only thing that changes is **who creates the
`Application` object itself**:

- **Direct management**: a human runs `kubectl apply` for each app, once.
  ArgoCD then only watches *inside* that app — the Deployments, the Helm
  values — for changes.
- **App-of-apps**: a parent `Application` watches a folder in Git, and every
  file in that folder is itself an `Application` definition. Add a new file,
  get a new app — nobody touches `kubectl`.

That distinction maps onto a genuinely simple question: **how many people,
other than you, need to add an app without asking you first?**

| | Direct management | App-of-apps |
|---|---|---|
| Adding a new app | Someone runs a `kubectl` command | A pull request — no cluster access needed |
| Who can add one | Whoever has cluster credentials | Anyone with repo write access |
| Blast radius of a mistake | One app | A bad commit to the parent can hit every child app at once |
| Templating risk | None | Real — placeholders must resolve before commit, not at apply |
| Suits how many apps | A handful you personally track | Dozens to hundreds |
| Suits how many teams | One (you) | Several, who shouldn't need your `kubectl` access |

Put plainly:

- **Running a lab or a single team's cluster, two or three apps, one
  maintainer?** Direct management. Nobody else needs self-service; the
  extra layer only adds places to make a mistake — as this post's whole
  middle section demonstrates.
- **Platform team, several product squads, each shipping their own
  services?** App-of-apps, or its cleaner modern cousin, `ApplicationSet` —
  because the point is specifically to stop being the bottleneck every team
  has to queue behind.
- **One app today, maybe a sibling eventually?** Don't build app-of-apps on
  spec. It's cheap to add the moment a second real consumer shows up, and
  genuinely more work to unwind once something else depends on it.

The repo includes both bootstrap paths side by side —
`05-bootstrap-argocd-apps.sh` for app-of-apps, `05-bootstrap-
argocd-apps-direct.sh` for direct management — plus the migration steps to
move a running cluster between them either direction, if you start on one
and outgrow it.

---

*The full lab — the setup scripts, the Application manifests (including the
direct-management alternative and the Grafana example), and a much more
detailed writeup of every fix above — is on [GitHub](https://github.com/simonjday/kind-demo-argocd) if you want to
break it yourself.*
