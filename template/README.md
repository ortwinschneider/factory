# Project seed

This directory is the template copied into every new project repo managed by the factory.
Do not work here directly; copy it into a new repo first.

A project repo is an **application plus its state machine**: issues are work items, labels
are state, native dependencies are the DAG, and PRs are delivery. See `AGENTS.md`.

## Start a new project

1. Create a new repo and copy the contents of this `template/` directory into it.
2. From the new repo root: `sh scripts/init-labels.sh` (creates the state-machine labels).
3. `sh scripts/init-project.sh [owner] [title] [repo]` — creates the GitHub Project board (Factory State / Operational / Cost / Epic / Briefing Tokens / Attempt / Lease Expiry) and links it.
4. Edit `.factory/factory.yaml`: set `project.name` (and `project.epic` when seeding one).
4. Register the repo in the factory's `targets/registry.yaml`.
5. Install the factory GitHub App on the repo.

## What is in here

```
AGENTS.md                     # project protocol
.factory/factory.yaml         # thin config; extends the factory kit
.github/                      # issue + PR templates
 docs/agents/                  # tracker, triage labels, domain-doc rules
 scripts/init-labels.sh        # creates state-machine labels
 scripts/init-project.sh       # creates Project board + fields + repo link
```

Role definitions, the state-machine contract, and sandbox policies are **not** copied here;
the dispatcher injects them from the factory kit at runtime.
