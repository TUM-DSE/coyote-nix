#!/usr/bin/env bash
set -euo pipefail

checker=${1:?usage: app-link-integrity-policy.sh CHECKER}
work=${TMPDIR:-/tmp}/app-link-integrity-policy
rm -rf "$work"
mkdir -p "$work"
export_sha=$(printf 'a%.0s' {1..64})
checkpoint_sha=$(printf 'b%.0s' {1..64})

write_result() {
  local outcome=$1 pins=$2 placement=$3 routing=$4
  jq -n \
    --arg outcome "$outcome" \
    --arg export "$export_sha" \
    --arg checkpoint "$checkpoint_sha" \
    --argjson pins "$pins" \
    --argjson placement "$placement" \
    --argjson routing "$routing" \
    '{outcome:$outcome,
      shell:{exportCmakeSha256:$export,routedLockedCheckpointSha256:$checkpoint},
      partitionPins:{identical:$pins},
      protectedStatic:{placement:{identical:$placement},routing:{identical:$routing}},
      reasons:["fixture compatibility mismatch"]}' > "$work/result.json"
}

write_result rejected false true true
bash "$checker" "$work/result.json" "$export_sha" "$checkpoint_sha" 0 2> "$work/warn.log"
grep -q '^WARNING: app-link compatibility verification rejected' "$work/warn.log"
if bash "$checker" "$work/result.json" "$export_sha" "$checkpoint_sha" 1 2> "$work/strict.log"; then
  echo 'REQUIRE_PR_VERIFY=1 accepted rejected app-link evidence' >&2
  exit 1
fi
grep -q '^ERROR: app-link compatibility verification rejected' "$work/strict.log"

printf '{malformed json\n' > "$work/result.json"
if bash "$checker" "$work/result.json" "$export_sha" "$checkpoint_sha" 0 2> "$work/malformed.log"; then
  echo 'malformed app-link evidence was accepted' >&2
  exit 1
fi
grep -q '^ERROR: malformed app-link integrity evidence' "$work/malformed.log"

write_result accepted true true true
if bash "$checker" "$work/result.json" "$(printf 'c%.0s' {1..64})" "$checkpoint_sha" 0 2> "$work/parent.log"; then
  echo 'app-link evidence for a different parent was accepted' >&2
  exit 1
fi
grep -q '^ERROR: app-link integrity evidence refers to different shell inputs' "$work/parent.log"
printf 'app-link integrity policy contract: PASS\n'
