# Usage: r5-bif-policy.sh <versal-r5-bif.py>
# The R5 BIF generator writes a BIF its checker accepts, and both refuse a BIF
# without delayed hand-off, another core, unsafe firmware names and another
# subsystem.
set -euo pipefail
bif=$1
refuses() {
  if python3 "$bif" "$@" >/dev/null 2>&1; then
    echo "ERROR: versal-r5-bif.py accepted $*" >&2
    exit 1
  fi
}
python3 "$bif" --output good.bif
python3 "$bif" --check good.bif
sed 's/delay_handoff//' good.bif >missing-delay.bif
refuses --check missing-delay.bif
sed 's/core=r5-0/core=a72-0/' good.bif >wrong-core.bif
refuses --check wrong-core.bif
refuses --output unsafe.bif --firmware-elf ../firmware.elf
refuses --output unsafe.bif --firmware-elf 'firmware image.elf'
refuses --output unsafe.bif --firmware-elf $'firmware.elf}\nimage { { core=a72-0'
refuses --output wrong-subsystem.bif --subsystem-id 0x1c000001
