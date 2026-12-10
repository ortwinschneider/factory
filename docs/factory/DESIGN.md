# Agentic Software Factory — Design Record

Status: **Draft — core decisions locked**
Last updated: 2026-12-10

This record captures the design of a GitHub-native software factory: a system where a
GitHub repository is the state machine and a set of agents are spawned as jobs in
response to state transitions. Intended to live in the factory repo as
`docs/factory/DESIGN.md`.

---

## 1. Core principles

1. **The repository is the only memory.** Every unit of work is a GitHub Issue. Labels
   encode state, native issue dependencies encode the DAG, PRs encode delivery. If it
   is not written to the issue, it did not happen.
2. **Agents are stateless workers.** Each job wakes on a state transition, reconstructs
   context from durable artifacts, does one unit of work, writes its result back, and
   dies. Nothing is carried between jobs in agent memory.
3. **Context is compiled, not chatted.** Handoff between agents is through artifacts
   (code, contracts, handoff comments, links) — never lossy agent-to-agent conversation.
4. **Two layers of policy.** OpenShell enforces infrastructure policy (network, FS,
   secrets, lifetime); the opencode agent enforces tool policy (edit/bash/etc.). Defense
   in depth.
5. **Humans own intent; machines own execution.** Deciding *what* to build is human-led.
   Executing a well-specified ticket is machine-led.
6. **Never degrade silently.** When something does not fit (context, budget), fail fast
   and escalate to a human.
7. **Evidence on the issue.** Every transition leaves a comment/artifact link so state
   is reconstructable and auditable.

---

## 2. Topology

```
GitHub (state of record)                      Dispatcher (control plane, self-hosted)
  issues / labels / native deps / PRs   <──>    ├─ poll loop + reconciliation
                                                 ├─ transition map
                                                 ├─ job queue + leases
                                                 ├─ run ledger (SQLite → Postgres)
                                                 └─ per-role job spec
                                                        │ create / exec / destroy
                                                        ▼
                                                 OpenShell (data plane)
                                                   one sandbox per job
                                                     └─ opencode run --agent <role>
```

- GitHub is authoritative for **work state**.
- The dispatcher DB is authoritative only for **operational state** (leases, attempts,
  sandbox ids, cost). It is never a second source of truth for work.
- The dispatcher runs locally during development and as a Deployment in
  Kubernetes/OpenShift later. Polling means it needs only **outbound** GitHub access — no
  ingress or public webhook endpoint.
- OpenShell is used via its **API** for the hot path (`create → exec/logs → destroy`); its
  CLI is used for operator debugging and local development.

---

## 3. State machine

### 3.1 Work states (labels on an issue)

```
idea ──▶ grilling ──▶ needs-spec ──▶ spec ──▶ needs-tickets ──▶ ready-for-agent
                                                                      │
                          ┌───────────────────────────────────────────┘
                          ▼
                     in-progress ──▶ in-review ──▶ ready-for-human ──▶ done
```

- `blocked` is **derived** from open native dependencies; it is not a label.
- `grilling` and `ready-for-human` are **human gates**. The factory pauses until a person
  acts. A grilling agent must never synthesize the human's side.

### 3.2 Automation boundary

```
[ human-owned ]    idea → grilling → spec → tickets
[ machine-owned ]  ready-for-agent → in-progress → in-review   (→ ready-for-human)
[ human gate ]     ready-for-human → done (merge approval)
```

The boundary is configurable (`automation.starts_at: ready-for-agent` and `automation.tickets_require_approval`). v1 automates from
`ready-for-agent` onward. Grilling, spec, and ticket breakdown are human-driven at first. When `tickets_require_approval: true`, `to-tickets` publishes `needs-approval` and a human flips `needs-approval → ready-for-agent` after reviewing the context manifest/estimate.

### 3.3 Operational labels (separate namespace)

Runtime state never shares a namespace with work state:

- `factory:running` — an active lease exists.
- `factory:needs-human` — escalated for a decision.
- `factory:context-overflow` — briefing exceeded the hard ceiling; human must split.
- `factory:retry-<n>` — attempt counter (or tracked in the ledger).

### 3.4 Transitions

| From | Trigger (detected by poll) | Owner | Action | To |
|---|---|---|---|---|
| `ready-for-agent` | frontier: deps closed + unassigned | dispatcher | claim (assign + `factory:running` + lease), launch implementer | `in-progress` |
| `in-progress` | job completed with PR | implementer | open PR against the epic integration branch | `in-review` |
| `in-progress` | job failed | dispatcher | destroy sandbox, burn attempt, revert or escalate | `ready-for-agent` / `factory:needs-human` |
| `in-review` | PR open | dispatcher | launch reviewer (different model family) | `ready-for-human` / `in-progress` |
| `ready-for-human` | human approves/merges | human | merge to integration branch, close issue | `done` |

All transitions are **compare-and-set**: re-read the current label and skip if it already
moved. Idempotency key: `(issue, target_state, head_sha)`.

---

## 4. Manual seed (dogfooding the first grilling)

The very first grilling step is manual:

1. A human runs `grill-with-docs` on the raw idea → produces the GLOSSARY/ADRs and a
   spec-shaped understanding.
2. `to-spec` publishes the spec issue (state `spec`).
3. `to-tickets` breaks it into vertical tracer-bullet tickets with native blocking edges,
   each starting at `ready-for-agent`.
4. Start the dispatcher. Its first poll finds the frontier and begins execution.

Adjustment needed for the factory: `to-spec` today stamps the spec `ready-for-agent`. In
the factory the **spec carries `spec`**, and only **tickets** carry `ready-for-agent`, so
the dispatcher never mistakes a spec for work.

---

## 5. Roles and policies

### 5.1 Roster

| Role | States it owns | Model class | opencode tool policy | Skills |
|---|---|---|---|---|
| `griller` (manual in v1) | `idea → grilling → needs-spec` | strongest reasoning | `edit: deny` except `GLOSSARY.md` / `docs/adr/**` | `grill-with-docs`, `domain-modeling` |
| `spec-writer` (manual in v1) | `needs-spec → spec` | strong reasoning | issue/comment writes only | `to-spec` |
| `ticket-breaker` (manual in v1) | `spec → needs-tickets → ready-for-agent` | strong | read code; create issues + deps | `to-tickets` |
| `implementer` | `ready-for-agent → in-progress → in-review` | coding specialist | `edit: allow`, scoped `bash` | `implement`, `tdd` |
| `reviewer` | `in-review` | **different family** | `edit: deny`, read + PR comments | `code-review` |
| `researcher` | AFK research tickets | cheap / fast | network read, no writes | `research` |
| `triager` | incoming issues | cheap | label management only | `triage` |
| `wayfinder` | huge efforts | strong | creates decision maps | `wayfinder` |

**Rule:** the reviewer must use a **different model family** than the implementer.

**No orchestrator in the hot path.** The dispatcher selects the role from the transition
map (§3.4) and runs exactly **one role per job/sandbox**, so it knows the role — and thus
the OpenShell policy and secrets — *before* the sandbox exists. Routing is not delegated to
an LLM. A separate, interactive `operator` agent (read-only; wraps the `factory` CLI) exists
for humans in Phase 1 and for debugging; it is never part of the production loop and never
`task`-dispatches roles.

### 5.2 Sandbox policy matrix (infrastructure layer)

| Role | Network egress | FS | Secrets | TTL |
|---|---|---|---|---|
| `griller` | model API only | repo ro, `docs/**` rw | model key | interactive |
| `spec-writer` | model API + `gh` | repo ro | GitHub App token | short |
| `ticket-breaker` | model API + `gh` | repo ro | GitHub App token | short |
| `implementer` | model API + registry + `git push` | repo rw (ticket branch) | App token, test creds | medium |
| `reviewer` | model API + `gh` | repo ro | App token | short |
| `researcher` | allowlisted docs hosts | repo ro | none | medium |

Two layers act together: the sandbox cannot be escaped by a bad prompt, and the agent
cannot use tools its role should not have even inside the box.

---

## 6. Dispatcher

### 6.1 Polling loop (no webhooks)

Each tick (default 45s):

1. One batched GraphQL query for:
   - frontier issues (`ready-for-agent`, unassigned, all native deps closed),
   - `factory:running` issues (lease reconciliation),
   - `in-review` PRs (review scheduling).
2. Advance a cursor (`updatedAt` / ETag) so only changed objects are re-read.
3. **Reconcile** desired jobs against running sandboxes: start missing, reap orphans.
4. Heartbeats are written to the ledger DB, not GitHub, to avoid timestamp churn.

Polling has no event ordering, so idempotency (CAS transitions) and leases are mandatory.

The dispatcher maps each transition to exactly one role (§3.4) and invokes
`opencode run --agent <role>` **directly** — there is no orchestrator agent between the
dispatcher and the role, so the role (and its sandbox policy) is known before creation.

### 6.2 Job lifecycle

1. Poll detects a transition.
2. Compute idempotency key; skip if already applied.
3. **Claim:** assign bot, add `factory:running`, write lease row.
4. Render job spec from `factory.yaml` (model, image, infra policy, skill allowlist,
   budgets).
5. Estimate briefing; if over the hard ceiling → escalate (see §8.4).
6. OpenShell: create sandbox → check out repo at baseline → inject short-lived token +
   role secrets + the role's provisioned skill set.
7. `opencode run --agent <role> --prompt <compiled briefing>`.
8. Stream logs; collect result (branch, PR, comment, issue edits).
9. Post summary comment; apply next label; release lease; destroy sandbox.
10. On failure: destroy, burn attempt, revert or escalate to `factory:needs-human`.

### 6.3 Failure handling

- **One active job per ticket** (lease + `factory:running`).
- **Global sandbox cap** `max_parallel_sandboxes`; queue the rest.
- **Frontier reconciliation** on a timer catches dropped states and drives parallelism.
- **Heartbeat + stale-lease reaper**: expired lease → revert label, destroy orphan.
- **Poison handling**: after N attempts → `factory:needs-human` with the failure transcript.

---

## 7. Integration branch — one per epic (locked)

- Branch: `integration/<epic-slug>`.
- Every ticket branches off it and merges back via PR.
- Every job in the epic checks it out; downstream tickets automatically see all merged
  blockers → **no merge-up transition** in the dispatcher.
- Because tickets only become ready when all dependencies are closed, the integration
  branch already contains their merged code. Code is the primary context channel.
- Guardrails:
  - ticket branches are **short-lived**;
  - the dispatcher owns merges (or uses a merge queue) to serialize the shared branch;
  - periodically merge `main` into the integration branch to bound drift;
  - the epic merges to `main` only when fully green.

Rejected alternative: one branch per ticket chain. Chains in a DAG share ancestors and
reconverge, so they are not disjoint; per-chain requires a merge-up step and hides sibling
work until then. Revisit only for very large efforts needing per-component isolation.

---

## 8. Context handoff

### 8.1 Three channels (in order of reliability)

**A. Code on the shared integration branch.** The strongest channel. Blocker code is
already merged when a ticket becomes ready; the agent reads actual implementation rather
than being told about it.

**B. Structured handoff comment** written by every job before it transitions out:

```md
## Handoff
### Delivered             (end-to-end behaviour now working)
### Decisions             (what was chosen, and why)
### Contracts changed     (interfaces, schema, API shapes)
### Where to look         (paths, PR link, commit sha)
### Gotchas for downstream
### Verification evidence (tests run, output)
```

**C. Dispatcher-compiled briefing** (bounded, see §8.3) from a per-ticket context manifest
written by `to-tickets`:

```yaml
provides:                       # what this ticket makes available downstream
  - interface: PaymentGateway.charge
    ref: docs/contracts/payment.md#charge
consumes:                       # what it relies on
  - PaymentGateway
touches: [src/payments/**]
context_estimate_tokens: 6200   # Tier-0 estimate, checked against the ceiling
```

### 8.2 Briefing contents

1. **Ambient/stable:** role prompt, `AGENTS.md`, GLOSSARY, relevant ADRs (every job).
2. **Task:** ticket body + acceptance criteria + relevant spec Implementation Decisions.
3. **Upstream contracts:** the **inlined `provides`** of every transitive blocker.
4. **Links, not dumps:** blocker handoff comments, blocker PRs, spec — fetchable via `gh`.
5. **Baseline:** `integration/<epic> @ <sha>` plus scope guardrails.

Contracts are inlined; code is available; narrative is linked. The final authority is the
merged code.

### 8.3 Token budget and tiers

The briefing must leave room for exploration, tool output, reasoning, and the handoff
write-up. Target: briefing ≤ ~25–40% of the model's context window.

| Tier | Contents | Policy when over budget |
|---|---|---|
| 0 — never drop | role, ticket body, acceptance criteria, **inlined contracts**, baseline sha, DoD | cannot drop |
| 1 — compress | spec Implementation Decisions, ADRs, glossary | summarize |
| 2 — link only | upstream handoff narratives, prior attempt logs, PR descriptions | replace with `see #<n>` |

Compile Tier 0 + Tier 1 to the target. If over: demote Tier 2 to links, then summarize
Tier 1.

### 8.4 Hard fail (locked)

If **Tier 0 + minimal Tier 1** exceeds the **hard ceiling** (e.g. 60% of the window):

- do **not** launch the job;
- apply `factory:needs-human` + `factory:context-overflow`;
- post the numbers (Tier-0 tokens, window, ceiling, headroom) and a suggested split.

Rationale: a ticket whose own contract and acceptance criteria do not fit is mis-sized.
The correct fix is splitting it via `to-tickets`, not a lossy prompt. This creates a
feedback loop: `to-tickets` uses the same ceiling as a sizing constraint and records
`context_estimate_tokens` on each ticket.

Record `briefing_tokens / window / headroom` in the run ledger on every job.

---

## 9. Clone strategies

For checking out the integration branch at commit `S`:

| Strategy | How | Pros | Cons | Where |
|---|---|---|---|---|
| Full shallow clone | `git clone --depth=1 --branch <integration>` | simple, isolated | network + disk per job; shallow history | local dev, small/medium repos |
| Partial clone | `--filter=blob:none` | small initial fetch, full history | lazy blob fetches can be slow/egress-bound | medium/read-heavy |
| Reference clone + worktree | bare mirror on PVC + `git worktree` per job | near-instant checkout, shared objects, low disk | shared object DB; serialize fetch/GC | **cluster default** |
| Persistent checkout + fetch | reuse checkout, `git fetch && checkout` | fastest | cross-job contamination risk | avoid |
| Archive tarball | `gh api .../tarball/<sha>` | no history, fastest for read-only | no history at all | reviewer / triager |

Recommended: **local = shallow full clone; cluster = bare mirror on a RWX PVC + per-job
worktree.** Downstream jobs always check out the integration branch, never `main`.

---

## 10. Cost accounting (per completed issue)

- **Per run:** ledger row `run_id, issue, role, model, input_tokens, output_tokens, cost,
  sandbox_id, started, ended, exit, attempt`.
- **Per issue:** sum of **all** runs for that issue (grilling, spec, ticket-break, every
  implement attempt, every review, retries) = "cost per completed issue".
- **Enforcement:**
  - per-run cap (`max_run_tokens`, plus per-agent `steps`);
  - per-issue budget (`max_issue_cost_usd`) → stop launching + `factory:needs-human`;
  - global daily cap.
- **Reporting:** rolling cost comment on the issue, final summary on `done`, mirrored to a
  GitHub Project custom field (queryable as cost per merged PR / per epic).
- Pricing comes from a per-model table in `factory.yaml`. Manual grilling can be counted
  later via a reporting-only run mode if whole-issue cost matters.

---

## 11. Security

- Never place a long-lived PAT in a sandbox.
- Use a **GitHub App**: the dispatcher holds one private key and mints a **repo-scoped,
  ~1-hour installation token per job**. Only that token enters the sandbox and dies with
  it.
- OpenShell is **default-deny egress**, with per-role allowlists (model API, registry,
  docs hosts).
- Secrets are injected at job start and destroyed with the sandbox; never baked into
  images.
- Reviewer/triager get read-only mounts so a bad review cannot mutate code.

### Why GitHub App over PAT

| | PAT | GitHub App installation token |
|---|---|---|
| Identity | a person | the app |
| Scope | account/org, coarse | selected repos, fine-grained permissions |
| Lifetime | long / static | ~1 hour, auto-expiring |
| If leaked from sandbox | acts as you everywhere | ≤1h, one repo, limited scopes |
| Rotation | manual | minted on demand from private key |
| Audit | shows the human | distinguishable as the app |
| Offboarding | breaks / leaks | unaffected |

---

## 12. Configuration — `factory.yaml` (illustrative)

```yaml
version: 1
automation:
  starts_at: ready-for-agent        # human owns idea→spec→tickets
  tickets_require_approval: false   # true -> needs-approval gate before ready-for-agent
  poll_interval_seconds: 45
  max_parallel_sandboxes: 4
  max_attempts: 3
integration:
  branch_pattern: "integration/{epic}"
  merge_strategy: merge-queue
github:
  app_id: <id>
  installation_id: <id>
  repository: owner/repo
context:
  window_tokens: 128000
  briefing_target_ratio: 0.30
  hard_ceiling_ratio: 0.60
pricing:
  <model-id>: { input_per_1k: 0.00, output_per_1k: 0.00 }
roles:
  implementer:
    agent: implementer
    model: <provider/model-id>
    image: factory/implementer:latest
    sandbox:
      network_egress: [model-api, package-registry, github]
      mount: rw
      ttl_seconds: 5400
    budgets:
      max_run_tokens: 200000
      max_issue_cost_usd: 5.00
    skills: [implement, tdd]
```

---

## 13. Proposed repo layout

```
AGENTS.md                     # protocol: labels are state; evidence on issues
opencode.json                 # providers, models, default agent
.opencode/agent/*.md          # role definitions (mode, model, permission, prompt)
.factory/state-machine.md     # transition table (human-readable contract)
.factory/factory.yaml         # role/job/budget config
.github/workflows/*.yml       # optional CI (not the dispatcher trigger)
docs/agents/                  # tracker + triage labels + domain config
docs/factory/DESIGN.md        # this document
```

**Skills are not vendored.** They live at `~/.config/opencode/skills` and are referenced via
`opencode.json` → `skills.paths`. They are an external dependency of execution: the
dispatcher must **provision them into every job** (mount or install alongside the kit) so a
sandbox can run a role. The factory repo alone is not self-contained for running agents.

---

## 14. Rollout phases

1. **Phase 0 — configure:** run `setup-matt-pocock-skills` (GitHub tracker, triage labels,
   domain docs); create the GitHub App.
2. **Phase 1 — manual state machine:** human runs `grill-with-docs → to-spec → to-tickets`;
   implementer/reviewer are then driven by hand, either through the `factory` CLI
   (`status` / `dispatch <issue>`) or by invoking the role agents directly. Proves handoffs
   without any automation in the loop.
3. **Phase 2 — dispatcher MVP (local):** polling, leases, job lifecycle, one implementer,
   sandbox create/exec/destroy via OpenShell API.
4. **Phase 3 — cluster:** dispatcher Deployment, Postgres ledger, RWX repo mirror +
   worktrees, frontier parallelism, reviewer diversity.
5. **Phase 4 — hardening:** budgets/cost reporting, retries/escalation, observability,
   optional automation of spec/tickets.

---

## 15. Decisions locked

- **D1** GitHub repo is the state machine; issues/labels/deps/PRs are the state.
- **D2** Dispatcher **polls** GitHub; no webhooks.
- **D3** Dispatcher is self-hosted: local first, Kubernetes/OpenShift later.
- **D4** OpenShell is the sandbox data plane, driven via its **API** (CLI for ops).
- **D5** Grilling/spec/tickets start **manual**; automation begins at `ready-for-agent`.
- **D6** **One integration branch per epic**; short-lived ticket branches; no merge-up.
- **D7** Context handoff via code + handoff comment + compiled briefing (three channels).
- **D8** Context budget with tiers; **hard-fail** and escalate on ceiling breach; the same
  ceiling is a `to-tickets` sizing constraint.
- **D9** **GitHub App** tokens, never PATs; per-job short-lived tokens.
- **D10** Reviewer uses a different model family from the implementer.
- **D11** Cost is tracked and enforced **per completed issue**, not just per run.
- **D12** Two policy layers: OpenShell infrastructure policy + opencode tool policy.
- **D13** **One role per job/sandbox**, selected deterministically by the dispatcher from
  the transition map; the dispatcher invokes `opencode run --agent <role>` directly. There
  is **no orchestrator agent in the hot path** — an intermediary LLM cannot apply per-role
  sandbox policy (it does not know the role until it decides) and would put sandbox
  lifecycle in an LLM. An optional interactive, read-only `operator` console (wrapping the
  `factory` CLI) is non-production.

---

## 16. Open questions

1. OpenShell API shape: what exactly does `create/exec/attach/destroy` return, and how are
   logs streamed? Determines the `SandboxProvider` interface.
2. Where the dispatcher's secret store lives locally vs. in OpenShift (App private key,
   model keys, test credentials).
3. Tokenizer + pricing source per model; how cost is computed when providers report usage
   differently.
4. Merge-queue implementation on the integration branch (native GitHub merge queue vs.
   dispatcher-owned serialized merges).
5. Who closes `ready-for-human → done`: human merge only, or auto-merge when checks pass.
6. Whether grilling ever becomes machine-assisted; if so, resumable (fresh sandbox per
   comment) vs. persistent sandbox with idle TTL.
7. Concurrency policy across multiple epics sharing one dispatcher.
8. Repo mirror update strategy on RWX PVC (fetch cadence, GC) under load.
```
