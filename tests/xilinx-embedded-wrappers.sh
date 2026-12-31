# The embedded-tool wrappers (on PATH) run each tool through the Xilinx shell
# $COYOTE_NIX_XILINX_SHELL (a fake that echoes its command) and refuse a
# Vitis version that is not installed.
set -euo pipefail
export COYOTE_NIX_XILINX_VERSION=2025.1
test "$(armr5-none-eabi-gcc --version)" = 'armr5-none-eabi-gcc --version'
test "$(armr5-none-eabi-readelf -h probe.elf)" = 'armr5-none-eabi-readelf -h probe.elf'
test "$(bootgen -arch versal)" = 'bootgen -arch versal'
test "$(xsdb -eval 'puts {hello world}')" = 'xsdb -eval puts {hello world}'
if COYOTE_NIX_XILINX_VERSION=2024.2 bootgen -help >/dev/null 2>&1; then
  echo "ERROR: wrapper accepted an absent Vitis version" >&2
  exit 1
fi
