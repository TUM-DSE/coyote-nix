#!/usr/bin/env bash
# The retained-region check accepts only evidence that every retained region
# is identical to the shell's routed configuration 0.
set -euo pipefail

checker=${1:?usage: app-retained-regions-policy.sh CHECKER}
work=${TMPDIR:-/tmp}/app-retained-regions-policy
rm -rf "$work"
mkdir -p "$work"
reference_sha=$(printf 'a%.0s' {1..64})
other_sha=$(printf 'b%.0s' {1..64})
region0=inst_shell/inst_dynamic/inst_user_wrapper_0
region1=inst_shell/inst_dynamic/inst_user_wrapper_1

# write_result PHASE OUTCOME CANDIDATE_ROUTING_SHA
write_result() {
  local phase=$1 outcome=$2 candidate_routing=$3
  jq -n \
    --arg phase "$phase" \
    --arg outcome "$outcome" \
    --arg reference "$reference_sha" \
    --arg routing "$reference_sha" \
    --arg candidateRouting "$candidate_routing" \
    --arg region0 "$region0" \
    --arg region1 "$region1" \
    'def snapshot($r): {primitiveCount: 12, placementSha256: $reference,
        internalNetCount: 40, boundaryNetCount: 3, sharedBoundaryNetCount: 2,
        routingSha256: $r};
     {schemaVersion: 1, api: "coyote.app-retained-regions/v1", phase: $phase,
      outcome: $outcome,
      reasons: (if $outcome == "accepted" then [] else ["fixture routing changed"] end),
      referenceCheckpointSha256: $reference,
      implementedRegions: ["inst_shell/inst_dynamic/inst_user_wrapper_2"],
      retainedRegions: [
        {path: $region0, identical: true, reference: snapshot($routing), candidate: snapshot($routing)},
        {path: $region1, identical: ($routing == $candidateRouting),
         reference: snapshot($routing), candidate: snapshot($candidateRouting)}]}' \
    > "$work/result.json"
}

reject() {
  local label=$1
  shift
  if bash "$checker" "$@" 2> "$work/rejected.log"; then
    echo "retained-region check accepted $label" >&2
    exit 1
  fi
  grep -q '^ERROR:' "$work/rejected.log"
}

write_result routed accepted "$reference_sha"
bash "$checker" "$work/result.json" routed "$reference_sha" "$region0" "$region1"

reject 'the wrong phase' "$work/result.json" link "$reference_sha" "$region0" "$region1"
reject 'another reference' "$work/result.json" routed "$other_sha" "$region0" "$region1"
reject 'a different retained set' "$work/result.json" routed "$reference_sha" "$region0"

write_result routed rejected "$other_sha"
reject 'a changed region' "$work/result.json" routed "$reference_sha" "$region0" "$region1"

# An accepted outcome whose snapshots differ is malformed.
write_result routed accepted "$other_sha"
reject 'inconsistent evidence' "$work/result.json" routed "$reference_sha" "$region0" "$region1"

printf '{malformed json\n' > "$work/result.json"
reject 'malformed evidence' "$work/result.json" routed "$reference_sha" "$region0" "$region1"
reject 'missing evidence' "$work/missing.json" routed "$reference_sha" "$region0" "$region1"

echo 'PASS: retained-region evidence policy'
