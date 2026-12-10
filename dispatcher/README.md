# dispatcher (Phase 2 — not implemented yet)

The dispatcher is the control plane. It is a single long-running process (local first,
then a Kubernetes/OpenShift Deployment) that serves every repo listed in
`targets/registry.yaml`.

## Responsibilities

- **Poll** each target repo (no webhooks): frontier issues, `factory:running` leases, and
  `in-review` PRs, advancing an `updatedAt`/ETag cursor.
- **Reconcile** desired jobs against running sandboxes; start missing, reap orphans.
- **Claim** tickets exclusively (assignee + `factory:running` + a lease row).
- **Compile briefings** with tier budgeting; hard-fail on context overflow.
- **Render job specs** from `kit/defaults.yaml` + the project's `.factory/factory.yaml` +
  `kit/policies.yaml`, and validate against `kit/factory.schema.json`.
- **Drive OpenShell** via its API: create sandbox → check out the target repo → inject the
  kit (roles, skills, state-machine contract) + a short-lived scoped token and secrets →
  `opencode run --agent <role>` → collect results → destroy.
- **Record** a run ledger row per job and aggregate cost per completed issue.
- **Transition** labels with compare-and-set semantics and post evidence.

## Secrets

- One GitHub **App** private key lives in the dispatcher's secret store; the dispatcher
  mints per-job installation tokens. Never PATs, never long-lived tokens in sandboxes.

## Local -> cluster

- Local: process + SQLite ledger + a local `SandboxProvider` (e.g. Docker) + shallow clone.
- Cluster: Deployment + Postgres ledger + a bare repo mirror on a RWX PVC + per-job
  `git worktree`; a `SandboxProvider` backed by OpenShell.

Keep the OpenShell client behind a small `SandboxProvider` interface so local and cluster
share the same logic.
