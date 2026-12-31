# reconfigure-app (on PATH) accepts a partial .bin image in a dry run and
# refuses a full-image extension.
set -euo pipefail
printf 'partial image\n' >"$TMPDIR/application.bin"
reconfigure-app --dry-run --device 2 --vfpga 3 "$TMPDIR/application.bin" |
  grep -F "COYOTE_RECONFIGURE_APP_READY device=2 vfpga=3 image=$TMPDIR/application.bin" >/dev/null
if reconfigure-app --dry-run "$TMPDIR/application.bit" >/dev/null 2>&1; then
  echo "ERROR: reconfigure-app accepted a full-image extension" >&2
  exit 1
fi
