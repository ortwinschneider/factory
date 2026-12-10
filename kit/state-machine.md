# Factory State Machine

The human-readable contract for the factory. The dispatcher implements this; every role
and skill must honour it.

## Work states

```
idea ──▶ grilling ──▶ needs-spec ──▶ spec ──▶ needs-tickets ──▶ [needs-approval] ──▶ ready-for-agent
                                                                            │
                           ┌────────────────────────────────────────────────┘
                           ▼
                      in-progress ──▶ in-review ──▶ ready-for-human ──▶ done
```

`needs-approval` is optional, enabled when `automation.tickets_require_approval: true` (default `false`).

- `blocked` is **derived** from open native dependencies; never applied as a label.
- `grilling` and `ready-for-human` are human gates.
- The spec issue carries `spec`; only implementation tickets carry `ready-for-agent`.

## Automation boundary

```
[ human-owned ]    idea → grilling → spec → tickets
[ machine-owned ]  ready-for-agent → in-progress → in-review
[ human gate ]     ready-for-human → done (merge approval)
```

Configurable via `automation.starts_at` and `automation.tickets_require_approval` in `.factory/factory.yaml`.

## Operational labels

| Label | Meaning |
| --- | --- |
| `factory:running` | An active lease exists on the issue. |
| `factory:needs-human` | Escalated; a human must decide. |
| `factory:context-overflow` | Briefing exceeded the hard ceiling; split the ticket. |
| `factory:retry-<n>` | Attempt counter (may instead live in the run ledger). |

## Transitions

| From | Trigger | Owner | Action | To |
| --- | --- | --- | --- | --- |
| `ready-for-agent` | Frontier: deps closed + unassigned | dispatcher | Claim (assign + `factory:running` + lease), launch implementer | `in-progress` |
| `in-progress` | Job completed with PR | implementer | Open PR against `integration/<epic>` | `in-review` |
| `in-progress` | Job failed | dispatcher | Destroy sandbox, burn attempt, revert or escalate | `ready-for-agent` / `factory:needs-human` |
| `in-review` | PR open | dispatcher | Launch reviewer (independent model family) | `ready-for-human` / `in-progress` |
| `ready-for-human` | Human approves and merges | human | Merge to integration branch, close issue | `done` |

## Invariants

1. **Compare-and-set**: every transition re-reads the current label and skips if it already
   moved. Idempotency key: `(issue, target_state, head_sha)`.
2. **One active job per ticket**: claim is exclusive via assignee + `factory:running` +
   lease row.
3. **One integration branch per epic**: `integration/<epic>`. Downstream work branches from
   it; never from `main`. No merge-up transition.
4. **Frontier definition**: `ready-for-agent` ∧ unassigned ∧ all native blockers closed.
5. **Evidence on the issue**: a comment or artifact link accompanies every transition.
6. **Hard fail on context overflow**: if Tier-0 briefing exceeds the ceiling, do not run —
   apply `factory:needs-human` + `factory:context-overflow` and post the numbers.
7. **Review independence**: the reviewer must use a different model family from the
   implementer.

## Failure handling

- One job per ticket; global sandbox cap; queue the rest.
- Frontier reconciliation runs on a timer (not webhooks) to catch dropped states.
- Heartbeat + stale-lease reaper: expired lease → revert label, destroy orphan sandbox.
- Poison ticket: after `automation.max_attempts` → `factory:needs-human` with the failure
  transcript.
