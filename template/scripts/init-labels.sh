#!/usr/bin/env sh
set -eu

# Create the factory state-machine labels in the current GitHub repo.
# Idempotent: `gh label create --force` updates a label if it already exists.

command -v gh >/dev/null 2>&1 || { echo "gh CLI is required" >&2; exit 1; }

label() {
  gh label create "$1" --color "$2" --description "$3" --force >/dev/null
}

# Work states
label "idea"            "ededed" "Raw idea, not yet refined"
label "grilling"        "fbca04" "Human-in-the-loop grilling in progress"
label "needs-spec"      "d4c5f9" "Grilling done; spec needed"
label "spec"            "c5def5" "Spec published; ready to break into tickets"
label "needs-tickets"   "d4c5f9" "Spec approved; tickets needed"
label "ready-for-agent" "0e8a16" "Fully specified; ready for an agent"
label "needs-approval"  "fbca04" "Ticket needs human approval before agent can start"
label "in-progress"     "1d76db" "Claimed; agent working"
label "in-review"       "5319e7" "PR open; under review"
label "ready-for-human" "b60205" "Needs a human decision or merge"

# Operational
label "factory:running"          "fbca04" "Factory lease active"
label "factory:needs-human"      "b60205" "Escalated to a human"
label "factory:context-overflow" "b60205" "Context budget exceeded; split the ticket"

# Triage roles not already covered
label "needs-triage" "ededed" "Maintainer needs to evaluate this issue"
label "needs-info"   "ededed" "Waiting on reporter for more information"
label "wontfix"      "ffffff" "Will not be actioned"

# Wayfinder
label "wayfinder:map"       "c5def5" "Wayfinder decision map"
label "wayfinder:research"  "c5def5" "Wayfinder research ticket"
label "wayfinder:prototype" "c5def5" "Wayfinder prototype ticket"
label "wayfinder:grilling"  "c5def5" "Wayfinder grilling ticket"
label "wayfinder:task"      "c5def5" "Wayfinder task ticket"

echo "Labels created/updated."
