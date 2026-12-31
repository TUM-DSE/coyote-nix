# Usage: r5-boot-package.sh <deployment>
# The R5 boot package composes the platform PDI and the firmware for r5-0 in
# the RPU subsystem with delayed hand-off.
set -euo pipefail
deployment=$1
test -s "$deployment/bitstreams/cyt_top.pdi"
bif=$deployment/composition/deployment.bif
grep -F 'type=bootimage, file=platform-base.pdi' "$bif" >/dev/null
grep -F 'id = 0x1c000000, name=rpu_subsystem, delay_handoff' "$bif" >/dev/null
grep -F 'core=r5-0, file=firmware.elf' "$bif" >/dev/null
test "$(jq -r .policy.core "$deployment/metadata/deployment.json")" = r5-0
