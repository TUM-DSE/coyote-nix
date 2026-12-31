# Usage: initial-configuration-reference.sh <prepare-app-shell-inputs.sh>
# A V80 region shell's full configuration checkpoint is required, hashed and
# validated when app inputs are assembled; a U280 shell has none.
set -euo pipefail
tool="$1"
shell="$TMPDIR/v80-shell"
mkdir -p "$shell/checkpoints/config_0" "$shell/checkpoints" "$shell/metadata"
printf 'fixture export\n' >"$shell/export.cmake"
printf 'fixture locked shell\n' >"$shell/checkpoints/shell_routed_locked.dcp"
printf 'complete implemented configuration\\n' \
  >"$shell/checkpoints/config_0/shell_routed_c0.dcp"
reference_sha256="$(sha256sum "$shell/checkpoints/config_0/shell_routed_c0.dcp" | cut -d ' ' -f 1)"
jq -n --arg referenceSha256 "$reference_sha256" '{
  kind: "coyote-shell",
  board: "v80",
  topology: {configurations: 1, regions: 3},
  compatibility: {id: "fixture-shell-id"},
  artifacts: [{
    path: "checkpoints/config_0/shell_routed_c0.dcp",
    sha256: $referenceSha256
  }]
}' >"$shell/metadata/shell.json"
printf 'fixture-shell-id\n' >"$shell/metadata/compatibility-id"

bash "$tool" assemble "$shell" "$TMPDIR/assembled"
cmp "$shell/checkpoints/config_0/shell_routed_c0.dcp" \
  "$TMPDIR/assembled/checkpoints/config_0/shell_routed_c0.dcp"
jq -e --arg sha256 "$reference_sha256" '
  .required == true
  and .checkpoint.path == "checkpoints/config_0/shell_routed_c0.dcp"
  and .checkpoint.sha256 == $sha256
  and .shellCompatibilityId == "fixture-shell-id"
  and (.shellMetadataSha256 | test("^[0-9a-f]{64}$"))
' "$TMPDIR/assembled/metadata/initial-configuration-reference.json" >/dev/null

printf 'replaced reference\n' >"$shell/checkpoints/config_0/shell_routed_c0.dcp"
if bash "$tool" validate "$shell"; then
  echo 'changed full configuration reference unexpectedly passed validation' >&2
  exit 1
fi
rm "$shell/checkpoints/config_0/shell_routed_c0.dcp"
if bash "$tool" assemble "$shell" "$TMPDIR/missing-reference"; then
  echo 'missing full configuration reference unexpectedly assembled' >&2
  exit 1
fi

u280="$TMPDIR/u280-shell"
mkdir -p "$u280/checkpoints" "$u280/metadata"
printf 'fixture export\n' >"$u280/export.cmake"
printf 'fixture locked U280 shell\n' >"$u280/checkpoints/shell_routed_locked.dcp"
jq -n '{
  kind: "coyote-shell",
  board: "u280",
  compatibility: {id: "fixture-u280-id"},
  artifacts: []
}' >"$u280/metadata/shell.json"
printf 'fixture-u280-id\n' >"$u280/metadata/compatibility-id"
bash "$tool" assemble "$u280" "$TMPDIR/u280-assembled"
jq -e '.required == false and .checkpoint == null' \
  "$TMPDIR/u280-assembled/metadata/initial-configuration-reference.json" >/dev/null
