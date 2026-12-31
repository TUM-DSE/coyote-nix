# Usage: v80-static-checkpoint-package.sh <static-build> <checkpoint-package>
# The V80 static checkpoint package carries the static build's checkpoints
# under PCIe-generation names and records them in its metadata.
set -euo pipefail
test -f "$2"/checkpoints/static_synthed_v80_gen5.dcp
test -f "$2"/checkpoints/static_routed_locked_v80_gen5.dcp
cmp "$1"/checkpoints/static/static_synthed.dcp \
  "$2"/checkpoints/static_synthed_v80_gen5.dcp
cmp "$1"/checkpoints/static_routed_locked.dcp \
  "$2"/checkpoints/static_routed_locked_v80_gen5.dcp
test -f "$2"/reports/static.rpt
jq -e '
  .schemaVersion == 1
  and .board == "v80"
  and .pcieGeneration == 5
  and .synthesizedCheckpoint == "checkpoints/static_synthed_v80_gen5.dcp"
  and .routedCheckpoint == "checkpoints/static_routed_locked_v80_gen5.dcp"
' "$2"/metadata/v80-static-checkpoints.json >/dev/null
