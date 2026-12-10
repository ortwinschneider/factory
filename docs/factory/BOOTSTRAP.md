# Bootstrapping a project into the factory

A complete, step-by-step walkthrough of taking a new application from zero to a repo the
factory can drive. Uses one running example throughout:

| Thing | Example value |
| --- | --- |
| GitHub org | `acme` |
| Project repo | `acme/payments-service` |
| Factory repo (local) | `~/dev/factory` |
| Project name | `payments-service` |
| First epic | `checkout-v1` |
| Integration branch | `integration/checkout-v1` |
| GitHub App installation id | `12345678` |
| Per-issue budget | `$5.00` |

> **Status note:** the dispatcher is Phase 2 and not implemented yet. Steps 1–9 are real
> today (manual Phase 1). Step 10 describes what the dispatcher will do once it exists — the
> wiring you do now is exactly what it will consume.

---

## 0. Prerequisites

- The factory repo is cloned locally (e.g. `~/dev/factory`).
- `gh` is authenticated with access to the org: `gh auth status`.
- You have created the factory **GitHub App** (org settings → Developer settings → GitHub
  Apps) with these permissions:
  - **Issues:** read & write
  - **Contents:** read & write
  - **Pull requests:** read & write
  - **Metadata:** read
  - Webhooks: **none** (the factory polls)
- The App's private key is stored outside any repo, e.g.
  `~/.config/factory/app-private-key.pem`.
- `ENMAAS_KEY` (or whichever model provider key) is available to the dispatcher.

---

## 1. Create the project repo

```sh
# From your dev directory
gh repo create acme/payments-service --private --clone
cd payments-service
```

Copy the template **including dotfiles** (note the `/.`):

```sh
cp -R ~/dev/factory/template/. .
```

You should now see:

```
AGENTS.md
.factory/factory.yaml
.github/ISSUE_TEMPLATE/{spec,ticket}.md
.github/pull_request_template.md
docs/agents/{issue-tracker,triage-labels,domain}.md
scripts/init-labels.sh
.gitignore
README.md
```

---

## 2. Create the state-machine labels

```sh
sh scripts/init-labels.sh
```

Verify:

```sh
gh label list --limit 100 | grep -E 'ready-for-agent|in-review|factory:'
```

You should see `idea`, `grilling`, `needs-spec`, `spec`, `needs-tickets`,
`ready-for-agent`, `in-progress`, `in-review`, `ready-for-human`, the `factory:*`
operational labels, the triage labels, and the `wayfinder:*` labels.

## 2b. Create the GitHub Project board

Labels drive the state machine; the board visualizes it:

```sh
sh scripts/init-project.sh [owner] [title] [repo]
# e.g. sh scripts/init-project.sh acme "payments-service — checkout-v1" acme/payments-service
```

This creates a Project with:
- **Factory State** (single-select): `idea, grilling, needs-spec, spec, needs-tickets, ready-for-agent, in-progress, in-review, ready-for-human, done, blocked` — mirrors work-state labels (blocked is derived)
- **Operational** (single-select): `none, factory:running, factory:needs-human, factory:context-overflow, factory:retry`
- **Cost (USD)** (number), **Epic** (text), **Briefing Tokens** (number), **Attempt** (number), **Lease Expiry** (date)
- Links the Project to the repo (requires `project` + `repo` scopes)

Verify:

```sh
gh project view 3 --owner @me --format json | jq .url
gh project field-list 3 --owner @me | grep -E 'Factory State|Operational|Cost'
```

The dispatcher will later mirror label transitions and `cost per completed issue` into these fields.

---

## 3. Configure the project

Edit `.factory/factory.yaml`. Only the thin, project-specific parts:

```yaml
version: 1
extends: factory-kit

project:
  name: payments-service
  epic: checkout-v1

automation:
  starts_at: ready-for-agent
  tickets_require_approval: false   # true -> tickets start as needs-approval for human review

integration:
  branch_pattern: "integration/{epic}"

roles: {}
budgets: {}
pricing: {}
```

`epic: checkout-v1` makes the integration branch `integration/checkout-v1`. Set `tickets_require_approval: true` to require a human to flip `needs-approval → ready-for-agent` after reviewing each ticket's context manifest and token estimate (see §9).

---

## 4. Create the epic integration branch

One integration branch per epic; all tickets for this epic branch from it.

```sh
git add -A
git commit -m "chore: seed payments-service from factory template"
git push -u origin HEAD

git checkout -b integration/checkout-v1
git push -u origin integration/checkout-v1
```

---

## 5. Register the target in the factory

In the **factory** repo (`~/dev/factory`), edit `targets/registry.yaml`:

```yaml
version: 1

targets:
  - repo: acme/payments-service
    installation_id: 12345678
    config_ref: main            # where the dispatcher reads .factory/factory.yaml
    enabled: true
    budgets:
      max_issue_cost_usd: 5.00
```

`config_ref` is the branch/ref the dispatcher reads the project config from — `main` is
fine; use the integration branch only if config should live there too.

---

## 6. Install the App on the project repo

- **Org-wide install:** Org settings → GitHub Apps → your factory App → **Configure** →
  *All repositories* (simplest; new repos are covered automatically).
- **Selected repos:** choose *Only select repositories* and add `acme/payments-service`.

The `installation_id` in the registry must be the installation that includes this repo.

---

## 7. Configure the dispatcher environment

In the factory repo, create `.env` (already git-ignored; never commit it):

```sh
cat > ~/dev/factory/.env <<'EOF'
ENMAAS_KEY=sk-...
GITHUB_APP_ID=98765
GITHUB_APP_INSTALLATION_ID=12345678
GITHUB_APP_PRIVATE_KEY_PATH=/home/you/.config/factory/app-private-key.pem
EOF
```

`GITHUB_APP_INSTALLATION_ID` is the default; the registry entry can override it per target.

---

## 8. Verify the wiring

```sh
# Repo + App access
gh repo view acme/payments-service --json nameWithOwner,visibility

# Labels exist
gh label list --repo acme/payments-service --limit 100 | wc -l

# Integration branch exists
git ls-remote --heads origin integration/checkout-v1

# Factory sees the target
cd ~/dev/factory && grep -A4 'acme/payments-service' targets/registry.yaml
```

If any of these fail, fix it before seeding work — the dispatcher will otherwise silently
skip the repo.

---

## 9. Seed the state machine

Create the idea, then run the human-owned stages (grilling → spec → tickets):

```sh
gh issue create --repo acme/payments-service \
  --title "Idea: one-tap checkout" \
  --label idea \
  --body "Customers abandon checkout because it takes too many steps. Explore a one-tap flow."
```

Then, in the project repo, with the engineering skills:

1. `grill-with-docs` → updates `GLOSSARY.md` / ADRs, produces a grilling summary.
2. `to-spec` → publishes a **spec issue** carrying `spec`.
3. `to-tickets` → publishes tickets with native blocking edges
   and `integration/checkout-v1` as the base. By default `ready-for-agent`; with
   `automation.tickets_require_approval: true` they start as `needs-approval` for
   human review of the context manifest (`provides/consumes/touches/context_estimate_tokens`, briefing estimate, and acceptance criteria).
   Approve by flipping `needs-approval → ready-for-agent`.

Example resulting tickets (auto mode):

```
#12  Introduce PaymentGateway seam        ready-for-agent, no blockers
#13  One-tap charge endpoint             ready-for-agent, blocked by #12
#14  Saved-card token storage            ready-for-agent, blocked by #12
#15  One-tap checkout UI                 ready-for-agent, blocked by #13, #14
```

The frontier is `#12`; the rest are blocked until their dependencies close.

---

## 10. Let the factory drive (Phase 2)

Once the dispatcher exists:

```sh
cd ~/dev/factory
./factory run --env .env        # illustrative; exact command TBD by the dispatcher
```

What it does for `acme/payments-service`:

1. Polls the repo, finds `#12` on the frontier, claims it (`assignee` + `factory:running`).
2. Creates an OpenShell sandbox, checks out `integration/checkout-v1`, injects the kit +
   a short-lived App token scoped to `acme/payments-service`.
3. Runs the `implementer` agent on `#12`; it opens a PR against `integration/checkout-v1`
   and posts a `## Handoff` comment.
4. Moves `#12` to `in-review`; runs the `reviewer` (different model family) →
   `ready-for-human`.
5. You approve and merge; `#12` closes and `#13`/`#14` enter the frontier.
6. Cost for every run is rolled up per issue (capped at `$5.00` by this target's budget).

---

## What success looks like

```
acme/payments-service
├── main
├── integration/checkout-v1        ← epic integration branch
├── 12-one-tap-payment-gateway     ← short-lived ticket branch (PR → integration)
│   ...
├── .factory/factory.yaml          ← thin project config
├── AGENTS.md
├── docs/agents/
└── stdlib app code...

Issue #12: idea? no → ready-for-agent → in-progress → in-review → ready-for-human
           → done (issue closed after merge)
```

And in the factory repo, `targets/registry.yaml` lists `acme/payments-service`, the App is
installed on it, and `factory:running` only ever appears while a job holds the lease.

---

## Common pitfalls

- **Missing dotfiles:** `cp -R template/. .` (with `/.`), not `cp -R template/* .`.
- **Labels not created:** tickets will be published but the dispatcher won't see them; run
  `init-labels.sh`.
- **App not installed on the repo:** the App can't mint a token for a repo it wasn't
  installed on; the target is skipped.
- **Wrong `installation_id`:** must match the installation that includes the repo.
- **Wrong `config_ref`:** the dispatcher reads `.factory/factory.yaml` from this ref; if it
  points at a branch without the file, the target fails validation.
- **No integration branch:** tickets must branch from `integration/<epic>`; create it in
  step 4.
- **Using a PAT "just for now":** don't. Use the App; a PAT in a sandbox is a
  whole-account leak.

---

## Checklist

- [ ] `acme/payments-service` created and template copied (with dotfiles)
- [ ] `scripts/init-labels.sh` run; labels verified
- [ ] `scripts/init-project.sh` run; Project board with Factory State / Operational / Cost verified
- [ ] `project.name` / `project.epic` set in `.factory/factory.yaml`
- [ ] `integration/checkout-v1` created and pushed
- [ ] Target added to `targets/registry.yaml` with the right `installation_id`
- [ ] Factory App installed on the repo
- [ ] Dispatcher `.env` set (key + App id + installation id + private key path)
- [ ] Wiring verified (`gh repo view`, labels, integration branch)
- [ ] Idea seeded; grilling → spec → tickets produced the frontier
- [ ] (Phase 2) Dispatcher running and picking up the frontier
