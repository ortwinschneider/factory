# Glossary

Domain vocabulary for the factory control plane. Terms are normative — use them as defined here in issues, PRs, and code.

## Core

| Term | Definition |
|------|------------|
| **Factory** | The control plane that drives many project repos. The repository is the state machine; agents are stateless workers. |
| **Control plane** | This repo (`factory`): dispatcher, kit, policies, template, target registry. Authoritative for operational state (leases, attempts, cost). |
| **Data plane** | OpenShell sandboxes: one per job, created/executed/destroyed via API. |
| **Target** | A project repo the factory serves (e.g. `acme/payments-service`). Registered in `targets/registry.yaml` with `installation_id` and `config_ref`. |
| **Registry** | `targets/registry.yaml` — the list of target repos the dispatcher polls. |
| **Kit** | The single source of truth for roles and policy: `.opencode/agent/*.md`, `kit/defaults.yaml`, `kit/policies.yaml`, `kit/factory.schema.json`, `kit/state-machine.md`. Injected into every sandbox. |
| **Epic** | A large unit of work with one integration branch (`integration/<epic>`). All tickets for the epic branch from and merge into it. Set as `project.epic` in `.factory/factory.yaml`. |

## State Machine

| Term | Definition |
|------|------------|
| **State machine** | The GitHub-native workflow: labels are state, native issue dependencies are the DAG, PRs are delivery. Contract in `kit/state-machine.md`. |
| **Work states** | `idea → grilling → needs-spec → spec → needs-tickets → ready-for-agent → in-progress → in-review → ready-for-human → done`. Labels on issues. |
| **`blocked`** | Derived, not a label. An issue is blocked while any native `blocked-by` dependency is open (count via `issue_dependencies_summary.blocked_by`). |
| **Operational labels** | `factory:running` (lease active), `factory:needs-human` (escalated), `factory:context-overflow` (briefing over hard ceiling), `factory:retry-<n>` (attempt counter). Separate namespace from work states. |
| **Spec issue** | The issue carrying `spec`. Holds the spec. Only implementation tickets carry `ready-for-agent` — dispatcher never mistakes a spec for work. |
| **Ticket** | An implementation issue starting at `ready-for-agent` with native blocking edges. Vertical tracer-bullet: delivers end-to-end slice. |
| **Frontier** | The set of `ready-for-agent` issues that are unassigned and have zero open blockers. What the dispatcher claims each poll tick. |
| **Transition** | A label change with compare-and-set semantics. Re-reads current label and skips if already moved. Idempotency key: `(issue, target_state, head_sha)`. Every transition leaves evidence (comment/artifact link) on the issue. |
| **Automation boundary** | `human-owned: idea → grilling → spec → tickets` → `machine-owned: ready-for-agent → in-progress → in-review` → `human gate: ready-for-human → done`. Configurable via `automation.starts_at` in `.factory/factory.yaml`. `grilling` and `ready-for-human` are human gates the factory pauses on. |

## Dispatcher & Leases

| Term | Definition |
|------|------------|
| **Dispatcher** | The long-running poll loop (45s default, `dispatcher/`). One batched GraphQL query per tick for frontier + `factory:running` + `in-review` PRs, advancing an `updatedAt`/ETag cursor. Reconciles desired jobs vs. running sandboxes; drives claim → sandbox → briefing → `opencode run --agent <role>` → result → transition. Local first (SQLite), later Kubernetes Deployment (Postgres). |
| **Ledger** | The dispatcher's operational DB — authoritative only for operational state, never work state (GitHub is). `run_id, issue, role, model, input_tokens, output_tokens, cost, sandbox_id, started, ended, exit, attempt` per run. Also stores heartbeats, briefing metrics, and aggregates **cost per completed issue** (sum of all runs for that issue) for `max_issue_cost_usd` enforcement and global daily caps. |
| **Lease** | Exclusive claim lock on a ticket. **Claim = assignee (bot) + `factory:running` label + lease row in ledger**. Guarantees one active job per ticket (polling has no ordering, so CAS + leases are mandatory). Held while job runs; released on success/failure with sandbox destroy. Label is the visible signal, DB row is the authoritative lock with TTL. |
| **Heartbeat** | Periodic write to the ledger proving a lease holder is alive. Written to ledger DB, not GitHub (avoids timestamp churn). |
| **Stale-lease reaper** | Each tick, expired lease (heartbeat missed / TTL exceeded) → revert label to `ready-for-agent`, destroy orphan sandbox. Part of frontier reconciliation. |
| **Claim** | The exclusive acquisition of a frontier ticket before work: `gh issue edit <n> --add-assignee @me --add-label factory:running` + lease row. First write before any work. |
| **Polling loop** | No webhooks; dispatcher polls with outbound-only GitHub access. Handles idempotency (CAS), queuing (`max_parallel_sandboxes`), and reconciliation on a timer. |
| **Reconciliation** | Each tick: start missing jobs, reap orphans, advance cursor. Catches dropped states and drives parallelism. |
| **Poison ticket** | After `automation.max_attempts` (default 3) failures, dispatcher stops retrying and escalates with `factory:needs-human` + failure transcript. |

## Context Handoff

| Term | Definition |
|------|------------|
| **Integration branch** | `integration/<epic>` — one per epic. Every ticket branch lives short-lived off it and merges back via PR. Downstream tickets see merged blocker code automatically (no merge-up transition). Periodically merge `main` into it to bound drift; epic merges to `main` only when fully green. |
| **Handoff comment** | Structured comment every job writes before transitioning out: `## Handoff` → Delivered / Decisions / Contracts changed / Where to look (paths, PR, sha) / Gotchas for downstream / Verification evidence. Second reliability channel after code. |
| **Briefing** | Dispatcher-compiled prompt for a job: ambient (role, `AGENTS.md`, GLOSSARY, ADRs) + task (ticket body, acceptance criteria) + upstream contracts (inlined `provides` of transitive blockers) + links (handoff narratives, PRs, spec) + baseline (`integration/<epic>@<sha>`). |
| **Context manifest** | Per-ticket YAML written by `to-tickets`: `provides` (interface + ref), `consumes`, `touches` (paths), `context_estimate_tokens`. Source for briefing budget and inlined contracts. |
| **Tiers** | Briefing budget: **Tier 0 — never drop** (role, ticket body, inlined contracts, baseline, DoD) → hard-fail if over ceiling. **Tier 1 — compress** (spec decisions, ADRs, glossary) → summarize. **Tier 2 — link only** (handoff narratives, prior logs) → replace with `see #<n>`. Target: briefing ≤ 25–40% of window. |
| **Hard ceiling** | `hard_ceiling_ratio` (0.60) × `window_tokens` (128k). If Tier 0 + minimal Tier 1 exceeds it, do NOT launch: apply `factory:needs-human` + `factory:context-overflow` and post numbers (Tier-0 tokens, window, ceiling, headroom) + suggested split. Feedback loop: `to-tickets` uses same ceiling as sizing constraint. |
| **Context overflow** | State when briefing exceeds hard ceiling. Ticket is mis-sized; fix by splitting, not lossy prompting. |
| **Three channels** | Reliability order: A) code on shared integration branch (strongest), B) structured handoff comment, C) dispatcher-compiled briefing. |

## Roles & Policy

| Term | Definition |
|------|------------|
| **Role** | Single job shape: `griller`, `spec-writer`, `ticket-breaker`, `implementer`, `reviewer`, `researcher`, `triager`, `wayfinder`, plus interactive `operator`. Dispatcher maps transition → exactly one role and invokes `opencode run --agent <role>` directly — no orchestrator LLM in hot path (role and its sandbox policy known before sandbox exists). |
| **Implementer** | `ready-for-agent → in-progress → in-review`. Coding specialist, `edit: allow`, `rw` mount. Opens PR against integration branch. Skills: `implement`, `tdd`. TTL 5400s. |
| **Reviewer** | `in-review`. Read-only, PR comments. Must use **different model family** from implementer. Skill: `code-review`. |
| **Griller / Spec-writer / Ticket-breaker** | Manual in v1 (`idea → grilling → needs-spec → spec → needs-tickets → ready-for-agent`). Future automation optional. Skills: `grill-with-docs`, `to-spec`, `to-tickets`. |
| **Sandbox policy** | Two layers: OpenShell infrastructure policy (network egress, FS mount `ro`/`rw`, secrets, TTL) + opencode tool policy. Per-role in `kit/policies.yaml`; project may override under `roles.<name>` in `.factory/factory.yaml`. |
| **GitHub App** | Auth method. Dispatcher holds one private key, mints **per-job, repo-scoped, ~1h installation token**. Never PATs (whole-account leak, long-lived, coarse scope). Only the short-lived token enters the sandbox. |
| **Review independence** | Invariant: reviewer model family ≠ implementer model family. |

## Cost

| Term | Definition |
|------|------------|
| **Cost per completed issue** | Sum of all runs for an issue (grilling + spec + ticket-break + every implement attempt + reviews + retries). Reported as rolling comment + final summary on `done` + GitHub Project custom field. |
| **Budgets** | Per-run `max_run_tokens` + per-issue `max_issue_cost_usd` + global daily cap. Enforced against ledger aggregates; breach → `factory:needs-human`. Pricing from per-model table in `factory.yaml`. |

## Git & Skills

| Term | Definition |
|------|------------|
| **SandboxProvider** | Interface behind OpenShell (`create → exec/logs → destroy`). Local = Docker + shallow clone; cluster = bare mirror on RWX PVC + `git worktree` per job. Keeps dispatcher logic shared. |
| **Clone strategies** | Shallow full clone (local), partial `--filter=blob:none`, reference clone + worktree (cluster default), archive tarball (reviewer/triager). Persistent checkout+fetch is avoided (contamination risk). |
| **Skills** | Referenced via `opencode.json → skills.paths` from `~/.config/opencode/skills`, not vendored. Dispatcher provisions them into every sandbox alongside the kit. Factory repo alone is not self-contained for running agents. |
