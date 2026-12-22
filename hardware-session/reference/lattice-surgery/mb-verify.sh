#!/usr/bin/env bash
# Check an `mb-run` console capture against the bundle's expected results.
#   mb-verify.sh CAPTURE SHARE_DIR REFERENCE_BIN OUT_DIR
# CAPTURE        console text containing mb-run's output (CR/LF allowed)
# SHARE_DIR      the bundle's share/ (cases.defects, expected.txt, graph.json,
#                decode.a72.log from the simulated accelerator)
# REFERENCE_BIN  microblossom_a72_reference (fusion-blossom checker)
# Writes decode.log, observed.txt, verify.txt to OUT_DIR. Exit 0 only if the
# log arrived intact, the decoder succeeded and observed.txt == expected.txt.
set -euo pipefail
capture=$1 share=$2 reference=$3 out=$4
mkdir -p "$out"
tr -d '\r' < "$capture" > "$out/capture.txt"
verdict() { printf '%s %s\n' "$1" "$2" | tee -a "$out/verify.txt"; }
: > "$out/verify.txt"
fail=0

exit_line=$(grep -m1 '^MB_EXIT=' "$out/capture.txt" || true)
sha_line=$(grep -m1 '^MB_LOG_SHA256=' "$out/capture.txt" || true)
[ "$exit_line" = "MB_EXIT=0" ] && verdict DECODER_EXIT "PASS ($exit_line)" || { verdict DECODER_EXIT "FAIL (${exit_line:-missing})"; fail=1; }
awk '/^MB_LOG_BEGIN$/{on=1; next} /^MB_LOG_END$/{on=0} on' "$out/capture.txt" > "$out/decode.log"
want_sha=$(sed -n 's/^MB_LOG_SHA256=\([0-9a-f]*\) .*/\1/p' <<<"$sha_line")
want_lines=$(sed -n 's/.* lines=\([0-9]*\)$/\1/p' <<<"$sha_line")
got_sha=$(sha256sum "$out/decode.log" | cut -d' ' -f1)
got_lines=$(wc -l < "$out/decode.log")
if [ -n "$want_sha" ] && [ "$got_sha" = "$want_sha" ] && [ "$got_lines" = "$want_lines" ]; then
  verdict TRANSFER "PASS (console copy sha256 $got_sha, $got_lines lines = A72 file)"
else
  verdict TRANSFER "FAIL (A72 ${want_sha:-?}/${want_lines:-?} lines, host $got_sha/$got_lines lines)"; fail=1
fi

grep -E '^A72_(HARDWARE|SUMMARY|LATENCY) ' "$out/decode.log" | tee -a "$out/verify.txt" || true
summary=$(grep -m1 '^A72_SUMMARY ' "$out/decode.log" || true)
if grep -q ' accelerator_errors=0 ' <<<"$summary" && grep -q ' repeat_mismatches=0$' <<<"$summary"; then
  verdict ACCELERATOR "PASS (no accelerator errors, repeated passes identical)"
else
  verdict ACCELERATOR "FAIL (${summary:-no summary})"; fail=1
fi

"$reference" canonical "$share/graph.json" "$share/cases.defects" "$out/decode.log" "$out/observed.txt" > "$out/canonical.log"
if cmp -s "$share/expected.txt" "$out/observed.txt"; then
  verdict BYTE_EXACT "PASS (observed.txt == expected.txt, $(wc -l < "$share/expected.txt") cases, sha256 $(sha256sum "$out/observed.txt" | cut -d' ' -f1))"
else
  diff "$share/expected.txt" "$out/observed.txt" | head -20 > "$out/expected.diff" || true
  verdict BYTE_EXACT "FAIL (see expected.diff)"; fail=1
fi

# The matchings themselves against the simulated accelerator (same decoder,
# same RTL): informational, since an equal-weight matching is also correct.
fields() { sed -n 's/^A72_CASE \(index=[0-9]* defects=[^ ]* matching=[^ ]*\) .*/\1/p' "$1"; }
if [ -f "$share/decode.a72.log" ]; then
  if cmp -s <(fields "$share/decode.a72.log") <(fields "$out/decode.log"); then
    verdict MATCHING_VS_SIM "identical ($(fields "$out/decode.log" | wc -l) cases)"
  else
    verdict MATCHING_VS_SIM "differs in $(diff <(fields "$share/decode.a72.log") <(fields "$out/decode.log") | grep -c '^>' || true) cases (informational)"
  fi
fi
"$reference" compare "$share/graph.json" "$share/cases.defects" "$out/decode.log" | grep -E '^A72_(COMPARE|MISMATCH)' | tee -a "$out/verify.txt" || true

[ "$fail" = 0 ] && verdict VERIFY PASS || verdict VERIFY FAIL
exit "$fail"
