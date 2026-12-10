# factory

The **control plane** of an agentic software factory: one dispatcher that drives many
project repos. Each project repo is its own state machine (issues, labels, native
dependencies, PRs); this repo holds the machinery that moves them.

See [`docs/factory/DESIGN.md`](docs/factory/DESIGN.md) for the full design record.

## How it fits together

- **This repo (control plane):** dispatcher, role kit, policies, project template, target
  registry.
- **Each project repo:** the application plus its state machine. It carries a thin
  `.factory/factory.yaml` that extends the kit and nothing else factory-specific.
- **One dispatcher, many targets.** A single GitHub App is installed on all targets; each
  job gets a short-lived, repo-scoped token.
- **The canonical transition contract** is `kit/state-machine.md`, injected into sandboxes
  at runtime.

## Layout

```
factory.yaml                 # control-plane config (poll, App, limits)
opencode.json                # for developing the factory itself
.env.example                 # control-plane secrets (never commit values)
.opencode/agent/*.md         # canonical role kit (single source of truth)
kit/
  defaults.yaml              # defaults merged under each project config
  factory.schema.json        # validates a project's .factory/factory.yaml
  policies.yaml              # sandbox policy + skill allowlist per role
  state-machine.md           # canonical transition contract
template/                    # seed copied into each new project repo
targets/registry.yaml        # project repos this dispatcher serves
dispatcher/                  # Phase 2 implementation (placeholder)
docs/factory/DESIGN.md       # design record
docs/factory/BOOTSTRAP.md    # step-by-step project setup guide
```

## Bootstrapping a project

End-to-end walkthrough with example data:
[`docs/factory/BOOTSTRAP.md`](docs/factory/BOOTSTRAP.md). In short:

1. Create the project repo and copy `template/` into it (including dotfiles).
2. Run `scripts/init-labels.sh` in the project repo.
3. Set `project.name` / `project.epic` in `.factory/factory.yaml`.
4. Create the `integration/<epic>` branch.
5. Add the repo to `targets/registry.yaml` and install the GitHub App on it.

## Status

Phase 0/1. Control-plane scaffold only; **no remote, no App, no dispatcher yet.**

## Notes

- Skills are referenced from `~/.config/opencode/skills` via `opencode.json`.
- All roles currently share the one configured EnMaaS model; give the reviewer a different
  family before Phase 3.
- Config loads at opencode startup; restart after editing agent files.
