#!/usr/bin/env sh
set -eu

OWNER="${1:-$(gh api user --jq .login)}"
TITLE="${2:-$(basename "$(pwd)")}"
REPO="${3:-$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || echo "")}"

if [ -z "${TITLE}" ]; then echo "usage: $0 [owner] [title] [repo]" >&2; exit 1; fi

echo "Creating GitHub Project: ${TITLE} (owner: ${OWNER})"
PROJ_JSON=$(gh project create --owner "${OWNER}" --title "${TITLE}" --format json)
PROJ_ID=$(echo "${PROJ_JSON}" | jq -r .id)
PROJ_NUMBER=$(echo "${PROJ_JSON}" | jq -r .number)
PROJ_URL=$(echo "${PROJ_JSON}" | jq -r .url)
echo "Created ${PROJ_URL} (number ${PROJ_NUMBER}, id ${PROJ_ID})"

create_field() {
  name="$1"; type="$2"; opts="$3"
  if [ "${type}" = "SINGLE_SELECT" ]; then
    gh project field-create "${PROJ_NUMBER}" --owner "${OWNER}" --name "${name}" --data-type "${type}" --single-select-options "${opts}" >/dev/null
  else
    gh project field-create "${PROJ_NUMBER}" --owner "${OWNER}" --name "${name}" --data-type "${type}" >/dev/null
  fi
  echo "  field: ${name} (${type})"
}

create_field "Factory State" SINGLE_SELECT "idea,grilling,needs-spec,spec,needs-tickets,needs-approval,ready-for-agent,in-progress,in-review,ready-for-human,done,blocked"
create_field "Operational" SINGLE_SELECT "none,factory:running,factory:needs-human,factory:context-overflow,factory:retry"
create_field "Cost (USD)" NUMBER ""
create_field "Epic" TEXT ""
create_field "Briefing Tokens" NUMBER ""
create_field "Attempt" NUMBER ""
create_field "Lease Expiry" DATE ""

if [ -n "${REPO}" ]; then
  REPO_ID=$(gh api "repos/${REPO}" --jq .node_id)
  gh api graphql -f query='mutation($pid:ID!,$rid:ID!){linkProjectV2ToRepository(input:{projectId:$pid,repositoryId:$rid}){repository{name}}}' -f pid="${PROJ_ID}" -f rid="${REPO_ID}" >/dev/null
  echo "Linked to repo ${REPO}"
else
  echo "Skipping repo link (no repo given/detected)"
fi

echo "Done: ${PROJ_URL}"
echo "Map: Factory State <-> labels (idea->done+blocked); Operational <-> factory:*; Cost <-> ledger cost per issue; Epic <-> .factory/factory.yaml epic"
