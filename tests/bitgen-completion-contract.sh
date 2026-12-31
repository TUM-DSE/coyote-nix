# Usage: bitgen-completion-contract.sh <bitgen snippet>
# The bitgen step accepts Vivado's completion marker (also after a nonzero
# cleanup exit) and refuses artifacts without a fresh marker.
set -euo pipefail
snippet=$1
mkdir -p fake-bin
printf '#!%s\n' "$BASH" >fake-bin/vivado
cat >>fake-bin/vivado <<'EOF'
mkdir -p "$build_dir/bitstreams"
case "$BITGEN_TEST_MODE" in
  success)
    touch "$build_dir/bitstreams/cyt_top.bit" "$build_dir/bitstreams/complete"
    exit 0
    ;;
  cleanup-failure)
    touch "$build_dir/bitstreams/cyt_top.bit" "$build_dir/bitstreams/complete"
    exit 1
    ;;
  artifact-only)
    touch "$build_dir/bitstreams/cyt_top.bit"
    exit 1
    ;;
  no-marker-success)
    touch "$build_dir/bitstreams/cyt_top.bit"
    exit 0
    ;;
  stale-failure)
    exit 1
    ;;
esac
exit 2
EOF
chmod +x fake-bin/vivado
export PATH="$PWD/fake-bin:$PATH"
run_case() {
  mode="$1"
  build_dir="$TMPDIR/$mode"
  export mode build_dir BITGEN_TEST_MODE="$mode"
  mkdir -p "$build_dir"
  : >"$build_dir/bitgen.tcl"
  bash -c "$(<"$snippet")"
}
run_case success
jq -e '.exitCode == 0 and .completionMarkerObserved and .anomaly == null' \
  "$TMPDIR/success/metadata/primary-tool.json" >/dev/null
run_case cleanup-failure
jq -e '.exitCode == 1 and .completionMarkerObserved and .anomaly == "post-completion-nonzero-exit"' \
  "$TMPDIR/cleanup-failure/metadata/primary-tool.json" >/dev/null
if run_case artifact-only; then
  echo 'bitgen unexpectedly accepted an artifact without a completion marker' >&2
  exit 1
fi
if run_case no-marker-success; then
  echo 'bitgen unexpectedly accepted a successful exit without a completion marker' >&2
  exit 1
fi
mkdir -p "$TMPDIR/stale-failure/bitstreams"
touch "$TMPDIR/stale-failure/bitstreams/cyt_top.bit" \
  "$TMPDIR/stale-failure/bitstreams/complete"
if run_case stale-failure; then
  echo 'bitgen unexpectedly accepted stale artifacts and completion marker' >&2
  exit 1
fi
