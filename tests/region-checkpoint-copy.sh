# Usage: region-checkpoint-copy.sh <copy-config-region-checkpoints.sh>
# Each region's synthesized checkpoint is copied to its own file; a missing
# region fails.
set -euo pipefail
helper="$1"
source="$TMPDIR/source"
destination="$TMPDIR/destination"
mkdir -p "$source"
for region in 0 1 2; do
  printf 'distinct-region-%s\n' "$region" >"$source/user_synthed_c0_$region.dcp"
done
bash "$helper" "$source" "$destination" 3
for region in 0 1 2; do
  test "$(<"$destination/user_synthed_c0_$region.dcp")" = "distinct-region-$region"
done

mkdir -p "$TMPDIR/default-source"
printf 'default-region\n' >"$TMPDIR/default-source/user_synthed_c0_0.dcp"
bash "$helper" "$TMPDIR/default-source" "$TMPDIR/default-destination" 1
test "$(<"$TMPDIR/default-destination/user_synthed_c0_0.dcp")" = default-region
test "$(find "$TMPDIR/default-destination" -type f | wc -l)" -eq 1

rm "$source/user_synthed_c0_1.dcp"
if bash "$helper" "$source" "$TMPDIR/missing-destination" 3; then
  echo 'missing region-1 checkpoint unexpectedly copied' >&2
  exit 1
fi
