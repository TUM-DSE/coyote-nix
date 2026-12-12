#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: $0 validate SHELL_PACKAGE | assemble SHELL_PACKAGE OUTPUT_DIR" >&2
  exit 2
}

[[ $# -ge 2 ]] || usage
mode="$1"
shell_package="$2"
case "$mode" in
  validate) [[ $# -eq 2 ]] || usage ;;
  assemble) [[ $# -eq 3 ]] || usage ;;
  *) usage ;;
esac

metadata="$shell_package/metadata/shell.json"
compatibility_id_file="$shell_package/metadata/compatibility-id"
reference_path="checkpoints/config_0/shell_routed_c0.dcp"

[[ -s "$metadata" ]] || { echo "ERROR: missing shell metadata: $metadata" >&2; exit 1; }
[[ -s "$compatibility_id_file" ]] || { echo "ERROR: missing shell compatibility ID: $compatibility_id_file" >&2; exit 1; }
[[ -s "$shell_package/export.cmake" ]] || { echo "ERROR: missing shell export.cmake" >&2; exit 1; }
[[ -s "$shell_package/checkpoints/shell_routed_locked.dcp" ]] || {
  echo "ERROR: missing locked shell checkpoint" >&2
  exit 1
}

board="$(jq -er '.board' "$metadata")"
shell_compatibility_id="$(jq -er '.compatibility.id' "$metadata")"
actual_compatibility_id="$(tr -d '\n' < "$compatibility_id_file")"
if [[ "$shell_compatibility_id" != "$actual_compatibility_id" ]]; then
  echo "ERROR: shell compatibility ID does not match shell metadata" >&2
  exit 1
fi

reference_sha256=""
if [[ "$board" == v80 ]]; then
  reference="$shell_package/$reference_path"
  [[ -s "$reference" ]] || {
    echo "ERROR: V80 shell lacks the complete routed config-0 reference required for PR verification: $reference" >&2
    exit 1
  }
  reference_sha256="$(sha256sum "$reference" | cut -d ' ' -f 1)"
  if ! jq -e \
    --arg path "$reference_path" \
    --arg sha256 "$reference_sha256" \
    '.artifacts | any(.path == $path and .sha256 == $sha256)' \
    "$metadata" >/dev/null; then
    echo "ERROR: full config-0 reference is not bound to the exact shell artifact manifest" >&2
    exit 1
  fi
fi

[[ "$mode" == validate ]] && exit 0

output_dir="$3"
mkdir -p "$output_dir/checkpoints/config_0" "$output_dir/metadata"
cp "$shell_package/export.cmake" "$output_dir/export.cmake"
cp "$shell_package/checkpoints/shell_routed_locked.dcp" \
  "$output_dir/checkpoints/shell_routed_locked.dcp"
cp "$metadata" "$output_dir/metadata/shell.json"
cp "$compatibility_id_file" "$output_dir/metadata/compatibility-id"

if [[ "$board" == v80 ]]; then
  install -m0644 "$shell_package/$reference_path" "$output_dir/$reference_path"
  jq -n \
    --arg shellPackage "$shell_package" \
    --arg compatibilityId "$shell_compatibility_id" \
    --arg metadataSha256 "$(sha256sum "$metadata" | cut -d ' ' -f 1)" \
    --arg path "$reference_path" \
    --arg sha256 "$reference_sha256" \
    '{
      schemaVersion: 1,
      api: "coyote-nix.initial-configuration-reference/v1",
      required: true,
      shellPackage: $shellPackage,
      shellCompatibilityId: $compatibilityId,
      shellMetadataSha256: $metadataSha256,
      checkpoint: {path: $path, sha256: $sha256}
    }' > "$output_dir/metadata/initial-configuration-reference.json"
else
  jq -n \
    --arg shellPackage "$shell_package" \
    --arg compatibilityId "$shell_compatibility_id" \
    --arg metadataSha256 "$(sha256sum "$metadata" | cut -d ' ' -f 1)" \
    '{
      schemaVersion: 1,
      api: "coyote-nix.initial-configuration-reference/v1",
      required: false,
      shellPackage: $shellPackage,
      shellCompatibilityId: $compatibilityId,
      shellMetadataSha256: $metadataSha256,
      checkpoint: null
    }' > "$output_dir/metadata/initial-configuration-reference.json"
fi
