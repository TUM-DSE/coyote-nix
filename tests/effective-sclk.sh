# Usage: effective-sclk.sh <probe-project> <expected MHz> [cmake flags...]
# Configures the probe against Coyote ($COYOTE_ROOT) and checks the static
# clock Coyote's validation chooses.
set -euo pipefail
project=$1 expected=$2
shift 2
build=$(mktemp -d)
mkdir -p "$build/fake-vivado/bin"
touch "$build/fake-vivado/bin/vivado"
chmod +x "$build/fake-vivado/bin/vivado"
XILINX_VIVADO="$build/fake-vivado" cmake -S "$project" -B "$build/build" "$@" >/dev/null
actual=$(<"$build/build/effective-sclk.txt")
if [ "$actual" != "$expected" ]; then
  echo "ERROR: static clock $actual MHz, expected $expected MHz for $*" >&2
  exit 1
fi
