# Usage: coyote-source-delta.sh <verifier> <proof> <candidate-source> <patch> <contract-id> <args-file>
# The verified Coyote source delta: its proof verifies and reproduces the
# candidate source; a tampered source, an extra proof entry and a tampered
# patch are rejected. <args-file> holds the verifier's other arguments, one
# per line (sources, IDs, revisions, policy, changed paths).
set -euo pipefail
tool=$1 proof=$2 candidate=$3 patch=$4 contract=$5
mapfile -t arguments <"$6"

# verify <patch> <proof>
verify() { python3 "$tool" verify "${arguments[@]}" --patch "$1" --proof "$2"; }
expect_rejection() {
  label=$1
  shift
  if "$@" >"$TMPDIR/$label.stdout" 2>"$TMPDIR/$label.stderr"; then
    echo "ERROR: source-delta verifier accepted $label" >&2
    exit 1
  fi
  grep -F 'ERROR:' "$TMPDIR/$label.stderr" >/dev/null
}

verify "$patch" "$proof"
diff --no-dereference --recursive "$candidate/" "$proof/source/"
jq -e '
  .failClosed == true
  and .outcome == "accepted"
  and .base.revision == "d0e293778b2e14c3b69c3e9e6295b10dabafe24e"
  and .candidate.revision == "a2ea6a76e93e526fc264d4a8eaa11291fc2f33e8"
  and [.changedPaths[].path] == [
    "scripts/cr_prjcts/cr_user.tcl.in",
    "tests/user_project_source_management/template_contract.tcl"
  ]
' "$proof/metadata/delta.json" >/dev/null
jq -e --arg contract "$contract" '
  .failClosed == true and .outcome == "accepted" and .deltaContractId == $contract
' "$proof/metadata/complete.json" >/dev/null

cp -a "$proof" "$TMPDIR/tampered-source"
chmod -R u+w "$TMPDIR/tampered-source"
printf '\nsource tamper\n' >>"$TMPDIR/tampered-source/source/scripts/cr_prjcts/cr_user.tcl.in"
expect_rejection tampered-source verify "$patch" "$TMPDIR/tampered-source"

cp -a "$proof" "$TMPDIR/unexpected-entry"
chmod -R u+w "$TMPDIR/unexpected-entry"
: >"$TMPDIR/unexpected-entry/uncontracted"
expect_rejection unexpected-proof-entry verify "$patch" "$TMPDIR/unexpected-entry"

cp "$patch" "$TMPDIR/tampered.patch"
chmod u+w "$TMPDIR/tampered.patch"
printf '\n# tamper\n' >>"$TMPDIR/tampered.patch"
expect_rejection tampered-patch verify "$TMPDIR/tampered.patch" "$proof"
