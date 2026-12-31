# Usage: protected-static-integrity.sh <test.tcl> <coyote-protected-static-integrity.tcl>
# The protected-static integrity gate accepts an unchanged static and rejects
# changed partition pins; its evidence files match their recorded hashes.
set -euo pipefail
cd "$TMPDIR"
tclsh "$1" \
  "$2"
gate="$TMPDIR/protected-static-integrity-fixture/gate.json"
rejected="$TMPDIR/protected-static-integrity-fixture/rejected-gate.json"
jq -e '
  .schemaVersion == 1
  and .api == "coyote-nix.protected-static-integrity/v1"
  and .kind == "coyote-protected-static-integrity"
  and .failClosed == true
  and .outcome == "accepted"
  and .phase == "route"
  and .partitionPaths == ["inst_shell"]
  and .partitionPins.identical == true
  and .partitionPins.reference == .partitionPins.candidate
  and .partitionPins.reference.objectCount == 2
  and .protectedStatic.placement.identical == true
  and .protectedStatic.placement.reference.objectCount == 2
  and .protectedStatic.routing.identical == true
  and .protectedStatic.routing.reference.objectCount == 2
  and (.evidence | length) == 6
  and .reasons == []
' "$gate" >/dev/null
jq -e '
  .failClosed == true
  and .outcome == "rejected"
  and .partitionPins.identical == false
  and (.reasons | length) > 0
' "$rejected" >/dev/null
while IFS=$'\t' read -r path expected; do
  test "$(sha256sum "$TMPDIR/protected-static-integrity-fixture/$path" | cut -d' ' -f1)" = \
    "$expected"
done < <(jq -r '.evidence[] | [.path, .sha256] | @tsv' "$gate")
