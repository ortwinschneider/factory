# Agent skills

### Issue tracker

GitHub issues in this repo (uses the `gh` CLI). See `docs/agents/issue-tracker.md`.

### Triage labels

Five canonical roles mapped 1:1 to label strings. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` at the root plus `docs/adr/`. See `docs/agents/domain.md`.

## Factory protocol

This project repo is managed by the software factory. It is a **state machine**: issues are
work items, labels are state, native issue dependencies are the DAG, PRs are delivery.
Agents are stateless workers.

The canonical transition contract is injected from the factory kit at runtime (canonical
source: `kit/state-machine.md` in the factory repo). The summary below is for humans.

### State labels

```
idea → grilling → needs-spec → spec → needs-tickets → ready-for-agent
     → in-progress → in-review → ready-for-human → done
```

- `blocked` is derived from open native dependencies; it is not a label.
- `grilling` and `ready-for-human` are human gates.
- The spec issue carries `spec`; only implementation tickets carry `ready-for-agent`.

### Automation boundary

Humans own `idea → grilling → spec → tickets`. The dispatcher automates from
`ready-for-agent` onward (`automation.starts_at` in `.factory/factory.yaml`).

### Operational labels

`factory:running`, `factory:needs-human`, `factory:context-overflow`, `factory:retry-<n>`.
These never overlap with work-state labels.

### Rules every agent follows

1. **Claim before working**: an issue is claimed by assigning it and adding
   `factory:running`. An open, unassigned `ready-for-agent` issue is unclaimed.
2. **Evidence on the issue**: every transition leaves a comment or artifact link so state
   is reconstructable.
3. **Write a structured handoff** before leaving a ticket:
   `## Handoff` → Delivered / Decisions / Contracts changed / Where to look / Gotchas /
   Verification evidence.
4. **One integration branch per epic**: `integration/<epic>`. Ticket branches are
   short-lived and merge back via PR. Never branch downstream tickets from `main`.
5. **Never synthesize the human's side** of a grilling session.
6. **Never silently degrade**: if context or budget does not fit, escalate with
   `factory:needs-human` (context overflow also gets `factory:context-overflow`).
7. **Independence**: the reviewer must use a different model family than the implementer
   once a second provider is configured.

### Where things live

- Transition contract: injected from the factory kit
- Per-project config: `.factory/factory.yaml` (thin; extends the kit)
- Role definitions: injected from the factory kit (override under `.opencode/agent/` only
  where a project genuinely differs)
