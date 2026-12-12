#!/usr/bin/env bash
set -euo pipefail

summary=${1:?usage: check-app-link-integrity.sh SUMMARY EXPORT_SHA256 LOCKED_DCP_SHA256 REQUIRE_PR_VERIFY}
expected_export=${2:?}
expected_checkpoint=${3:?}
require_pr_verify=${4:?}

if [[ ! -f $summary ]]; then
  echo "ERROR: app-link integrity evidence is missing: $summary" >&2
  exit 1
fi
if [[ ! $expected_export =~ ^[0-9a-f]{64}$ || ! $expected_checkpoint =~ ^[0-9a-f]{64}$ ]]; then
  echo "ERROR: expected app-link parent input hashes are malformed" >&2
  exit 1
fi
case "$require_pr_verify" in
  0 | 1) ;;
  *) echo "ERROR: REQUIRE_PR_VERIFY policy must be 0 or 1" >&2; exit 1 ;;
esac

if ! jq -e '
  type == "object"
  and (.outcome == "accepted" or .outcome == "rejected")
  and (.shell.exportCmakeSha256 | type == "string" and test("^[0-9a-f]{64}$"))
  and (.shell.routedLockedCheckpointSha256 | type == "string" and test("^[0-9a-f]{64}$"))
  and (.partitionPins.identical | type == "boolean")
  and (.protectedStatic.placement.identical | type == "boolean")
  and (.protectedStatic.routing.identical | type == "boolean")
  and ((.outcome == "accepted") == (
    .partitionPins.identical
    and .protectedStatic.placement.identical
    and .protectedStatic.routing.identical
  ))
' "$summary" >/dev/null; then
  echo "ERROR: malformed app-link integrity evidence: $summary" >&2
  jq . "$summary" >&2 || true
  exit 1
fi

if ! jq -e \
  --arg export "$expected_export" \
  --arg checkpoint "$expected_checkpoint" \
  '.shell.exportCmakeSha256 == $export
   and .shell.routedLockedCheckpointSha256 == $checkpoint' \
  "$summary" >/dev/null; then
  echo "ERROR: app-link integrity evidence refers to different shell inputs: $summary" >&2
  jq . "$summary" >&2 || true
  exit 1
fi

if [[ $(jq -r '.outcome' "$summary") == accepted ]]; then
  exit 0
fi
if [[ $require_pr_verify == 1 ]]; then
  echo "ERROR: app-link compatibility verification rejected the candidate: $summary" >&2
  jq -r '.reasons[]? | "  - " + .' "$summary" >&2
  exit 1
fi

echo "WARNING: app-link compatibility verification rejected the candidate: $summary" >&2
jq -r '.reasons[]? | "  - " + .' "$summary" >&2
