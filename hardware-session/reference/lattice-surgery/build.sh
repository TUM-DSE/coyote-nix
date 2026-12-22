#!/usr/bin/env bash
# Build everything the lattice-surgery MicroBlossom A72 session on rose needs (on ian) and
# record it in artifacts.env. Same monolithic flow as r02 (../../../a72/microblossom-hw):
# example 14's A72 static/shell with the MicroBlossom vFPGA, here generated for the
# lattice-surgery decoding graph (micro-blossom feature/lattice-surgery-graph,
# microblossom-a72-lattice-surgery-*). Nix-provided tools only.
#   build.sh sw    decoder, simulation tools, accelerator RTL, syndrome sets with their
#                  simulated decodes and expected results, Linux bundle
#   build.sh hw    the Vivado build and boot image (guarded: 1-min load < 52, RAM > 150 GB)
#   build.sh gate  timing gate of the routed image (whole design, 333 MHz static included)
#   build.sh env   write artifacts.env
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
G=$HERE/gcroots
mkdir -p "$G"
MB_REV=${MB_REV:?set MB_REV to the micro-blossom feature/lattice-surgery-graph commit}
COYOTE_NIX_REV=${COYOTE_NIX_REV:-d7ad84a60f091faa89c40d71d9b522494770f1d0}
COYOTE_REV=${COYOTE_REV:-81d0c8478ea63e71c8df83c74224977132fc499b}
MB="git+file:///home/theo/.worktrees/microblossom/lattice-surgery-graph?ref=refs/heads/feature/lattice-surgery-graph&rev=$MB_REV"
# r02's static/shell inputs, evaluated as coyote-nix's own flake does (its nixpkgs).
O=(--override-input coyote-nix "git+file:///home/theo/.worktrees/coyote-nix/feat-v80-a72?ref=refs/heads/feat/v80-a72&rev=$COYOTE_NIX_REV"
   --override-input coyote "git+file:///home/theo/.worktrees/coyote-fork/feat-v80-a72?ref=refs/heads/feat/v80-a72&rev=$COYOTE_REV"
   --override-input coyote-nix/coyote "git+file:///home/theo/.worktrees/coyote-fork/feat-v80-a72?ref=refs/heads/feat/v80-a72&rev=$COYOTE_REV"
   --override-input coyote-nix/nixpkgs github:NixOS/nixpkgs/0c88e1f2bdb93d5999019e99cb0e61e1fe2af4c5)
SWEEP=${SWEEP:-$HERE/../sweep}
SETS=${SETS:-p1e-03 p5e-03 p1e-02}
SET_SHOTS=${SET_SHOTS:-1000}
APP=legacyPackages.x86_64-linux.microblossom-a72-lattice-surgery-coyote-application

case "${1:-}" in
sw)
  nix build "$MB#microblossom-a72" -o "$G/decoder" -L
  nix build "$MB#microblossom-a72-sim-tools" -o "$G/sim-tools" -L
  nix build "$MB#microblossom-a72-lattice-surgery-sim-e2e" -o "$G/sim-e2e" -L
  nix build "$MB#microblossom-a72-lattice-surgery-accelerator-rtl" -o "$G/rtl" -L
  nix build "$MB#microblossom-a72-lattice-surgery-vfpga-source" -o "$G/vfpga-source" -L
  nix build --inputs-from "$MB" nixpkgs#qemu-user -o "$G/qemu-user"
  nix build --inputs-from "$MB" nixpkgs#cpio -o "$G/cpio"
  # Syndrome sets: the first SET_SHOTS shots of each sweep corpus, decoded on the image's
  # graph (p = 0.001 weights) by the A72 binary against the simulated accelerator.
  sets=$HERE/sets
  rm -rf "$sets" "$HERE/sim"; mkdir -p "$sets" "$HERE/sim"
  for s in $SETS; do
    mkdir -p "$sets/$s"
    python3 - "$SWEEP/$s/inputs/cases.defects" "$sets/$s/cases.defects" "$SET_SHOTS" <<'PY'
import sys
data, n, out, count = open(sys.argv[1], "rb").read(), int(sys.argv[3]), bytearray(), 0
for i in range(0, len(data), 4):
    out += data[i:i + 4]
    if data[i:i + 4] == b"\xff\xff\xff\xff":
        count += 1
        if count == n:
            break
assert count == n, f"only {count} syndromes"
open(sys.argv[2], "wb").write(out)
PY
    MICROBLOSSOM_SIM_CACHE=$HERE/sim-cache nice -n 10 "$G/sim-e2e/bin/microblossom-a72-lattice-surgery-sim-e2e" \
      --skip-contract --cases-file "$sets/$s/cases.defects" --repeat 2 --cycle-trace \
      --workdir "$HERE/sim/$s" > "$HERE/sim/$s.log" 2>&1 || { tail -20 "$HERE/sim/$s.log"; exit 1; }
    grep -q '^A72_EXPECTED_MATCH ' "$HERE/sim/$s.log"
    grep -q '^A72_RTL_PARITY identical ' "$HERE/sim/$s.log"
    cp "$HERE/sim/$s/expected.txt" "$HERE/sim/$s/decode.a72.log" "$HERE/sim/$s/decode.cycles" "$sets/$s/"
    cp "$G/rtl/graph.json" "$sets/$s/graph.json"
  done
  nix build --impure -o "$G/bundle" --expr "import $HERE/bundle.nix {
    decoder = \"$(readlink -f "$G/decoder")\"; rtl = \"$(readlink -f "$G/rtl")\"; sets = $sets; }"
  ;;
hw)
  "$HERE/guarded.sh" nix build "${O[@]}" "$MB#$APP.hw" -o "$G/hw" -L
  "$HERE/guarded.sh" nix build "${O[@]}" "$MB#$APP.bootImage" -o "$G/boot-image" -L
  ;;
gate)
  rpt=$G/hw/reports/shell_timing_summary.rpt
  awk '/Design Timing Summary/{f=1} f&&/^ +-?[0-9]/{print "WNS", $1, "TNS", $2, "failing", $3, "WHS", $5, "THS", $6, "hold failing", $7; exit}' "$rpt" | tee "$HERE/gate.txt"
  read -r _ wns _ tns _ nf _ whs _ ths _ nh < "$HERE/gate.txt"
  awk -v w="$wns" -v n="$nf" -v h="$whs" -v m="$nh" 'BEGIN{exit !(w >= 0 && n == 0 && h >= 0 && m == 0)}' \
    && echo "GATE PASS (all clocks incl. 333 MHz static: setup and hold met)" | tee -a "$HERE/gate.txt" \
    || { echo "GATE FAIL" | tee -a "$HERE/gate.txt"; exit 1; }
  grep -E 'clkout1_primitive +' "$rpt" | head -3 | tee -a "$HERE/gate.txt"
  grep -q 'Routing Status' "$G/hw/reports/shell_route_status.rpt" 2>/dev/null || true
  ;;
env)
  T=/home/theo/research/qshell-project/.build/a72/hw-amy-2026-12-20/gcroots
  info=$(sed -n 's/^A72_HARDWARE info=\([0-9a-f,]*\) .*/\1/p' "$HERE/sets/$(set -- $SETS; echo "$1")/decode.a72.log")
  good=/nix/store/652nng2vgyl5q94v799j808z5hs4aixx-qshell-v80-shell-0.1.0/bitstreams/cyt_top.pdi
  sha() { sha256sum "$1" | cut -d' ' -f1; }
  {
    echo "# Generated by build.sh env on $(hostname) $(date -u +%FT%TZ)"
    echo "# micro-blossom $MB_REV, coyote-nix $COYOTE_NIX_REV, coyote-fork $COYOTE_REV"
    echo "PDI=$(readlink -f "$G/boot-image")/bitstreams/cyt_top_apu.pdi"
    echo "PDI_SHA256=$(sha "$G/boot-image/bitstreams/cyt_top_apu.pdi")"
    echo "HW=$(readlink -f "$G/hw")"
    echo "GOOD=$good"
    echo "GOOD_SHA256=$(sha $good)"
    echo "BUNDLE=$(readlink -f "$G/bundle")"
    echo "INITRAMFS_SHA256=$(sha "$G/bundle/initramfs.cpio")"
    echo "SETS=\"$SETS\""
    for s in $SETS; do
      v=$(echo "$s" | tr -c 'A-Za-z0-9\n' _)
      echo "CASES_SHA256_$v=$(sha "$G/bundle/share/sets/$s/cases.defects")"
      echo "EXPECTED_SHA256_$v=$(sha "$G/bundle/share/sets/$s/expected.txt")"
    done
    echo "DECODER=$(readlink -f "$G/decoder")"
    echo "DECODER_SHA256=$(sha "$G/decoder/bin/microblossom-a72")"
    echo "MB_RUN_SHA256=$(sha "$HERE/mb-run")"
    echo "EXPECTED_INFO=$info"
    echo "REFERENCE=$(readlink -f "$G/sim-tools")/bin/microblossom_a72_reference"
    echo "SIM_E2E=$(readlink -f "$G/sim-e2e")/bin/microblossom-a72-lattice-surgery-sim-e2e"
    echo "QEMU_AARCH64=$(readlink -f "$G/qemu-user")/bin/qemu-aarch64"
    echo "CPIO=$(readlink -f "$G/cpio")/bin/cpio"
    echo "PROGRAM_CLI=$(readlink -f "$T/r0")/bin/program-cli"
    echo "BOOT=$(readlink -f "$T/r2")/bin/coyote-v80-apu-boot"
    echo "HOG=/nix/store/1v24r0adqyxllqc3fbpl3g0qk1881ac1-fpgahog-runtime-0.5.0/bin/fpgahog"
    ko=/nix/store/jlrlwcl87r54as11qrnbwjrlw277lv1k-coyote-driver-versal-rose-running-0.1.0/lib/modules/6.18.68/extra/coyote_driver.ko
    echo "DRIVER_KO=$ko"
    echo "DRIVER_SHA256=$(sha $ko)"
  } > "$HERE/artifacts.env"
  cat "$HERE/artifacts.env"
  ;;
*) echo "usage: build.sh sw|hw|gate|env" >&2; exit 2 ;;
esac
