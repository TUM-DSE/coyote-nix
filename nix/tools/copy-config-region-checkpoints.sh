#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: $0 SOURCE_CONFIG_DIR DEST_CONFIG_DIR REGION_COUNT" >&2
  exit 2
}

[[ $# -eq 3 ]] || usage
source_dir="$1"
destination_dir="$2"
region_count="$3"

if [[ ! "$region_count" =~ ^[0-9]+$ ]] || (( region_count < 1 || region_count > 15 )); then
  echo "ERROR: region count must be an integer from 1 through 15: $region_count" >&2
  exit 1
fi
if [[ ! -d "$source_dir" ]]; then
  echo "ERROR: source config checkpoint directory is missing: $source_dir" >&2
  exit 1
fi

mkdir -p "$destination_dir"
for ((region = 0; region < region_count; region++)); do
  checkpoint="user_synthed_c0_${region}.dcp"
  source_checkpoint="$source_dir/$checkpoint"
  if [[ ! -s "$source_checkpoint" ]]; then
    echo "ERROR: missing synthesized checkpoint for region $region: $source_checkpoint" >&2
    exit 1
  fi
  install -m0644 "$source_checkpoint" "$destination_dir/$checkpoint"
done
