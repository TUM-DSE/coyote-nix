#!/usr/bin/env bash
# Checks Coyote's coyote.app-retained-regions/v1 evidence: every region the
# application did not implement is identical to the shell's routed
# configuration 0.
set -euo pipefail

summary=${1:?usage: check-app-retained-regions.sh SUMMARY PHASE REFERENCE_SHA256 [RETAINED_PATH...]}
phase=${2:?}
reference_sha256=${3:?}
shift 3

if [[ ! -f $summary ]]; then
  echo "ERROR: retained-region evidence is missing: $summary" >&2
  exit 1
fi
if [[ ! $reference_sha256 =~ ^[0-9a-f]{64}$ ]]; then
  echo "ERROR: expected reference checkpoint hash is malformed" >&2
  exit 1
fi

expected_paths=$(printf '%s\n' "$@" | jq -R . | jq -sc 'map(select(. != ""))')

if ! jq -e \
  --arg phase "$phase" \
  --arg reference "$reference_sha256" \
  --argjson expected "$expected_paths" \
  '
    type == "object"
    and .schemaVersion == 1
    and .api == "coyote.app-retained-regions/v1"
    and .phase == $phase
    and .referenceCheckpointSha256 == $reference
    and (.retainedRegions | type == "array")
    and ([.retainedRegions[].path] == $expected)
    and (.outcome == "accepted")
    and (.reasons == [])
    and all(.retainedRegions[];
      .identical == true
      and .reference == .candidate
      and (.reference.primitiveCount | type == "number" and . > 0)
      and (.reference.placementSha256 | type == "string" and test("^[0-9a-f]{64}$"))
      and (.reference.routingSha256 | type == "string" and test("^[0-9a-f]{64}$")))
  ' "$summary" >/dev/null; then
  echo "ERROR: retained application regions are not shown identical to the shell: $summary" >&2
  jq . "$summary" >&2 || true
  exit 1
fi
