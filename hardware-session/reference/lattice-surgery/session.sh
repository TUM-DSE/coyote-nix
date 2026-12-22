#!/usr/bin/env bash
# Lattice-surgery MicroBlossom decode on the V80 A72: one hardware session on rose.
# Modeled on r02 (../../../a72/microblossom-hw/session-rose.sh); the image's vFPGA
# carries the accelerator generated for the d=3 ZZ lattice-surgery decoding graph.
#
#   session.sh RUN_NAME              hardware session (amy, needs sudo -n and the V80)
#   session.sh --dry-run RUN_NAME    no board access: check every artifact, hash and
#                                    command, and run the on-target script and the
#                                    verification against the simulated vFPGA
#
# Hardware sequence (the proven a72.sh flow, ../pcie-debug/a72.sh):
#   preflight + fpgahog claim (released by the EXIT trap)
#   program the MicroBlossom A72 boot image over JTAG (program-cli)
#   remove/rescan only root port 80:01.1; require DLActive+ and BARs 0/2/4
#   host reads the vFPGA build identity at BAR4+0x120000 (MicroBlossom info words)
#   U-Boot prompt on the V80 UART, push Linux (coyote-v80-apu-boot, mailbox 16)
#   on the A72: per syndrome set, mb-run = microblossom-a72 decode of the set,
#     REPEAT passes for CNTVCT latency (p50/p99), log copied back over the console
#   host: per set, byte-exact comparison with fusion-blossom's expected weights and
#     with the matchings the simulated accelerator (same RTL) produced
#   EXIT trap: program the known-good 652nng shell, rescan 80:01.1, release
#
# The MicroBlossom vFPGA is part of the boot image (Coyote's A72 static is
# built in one piece with its shell and vFPGA), so no partial reconfiguration
# and no Coyote driver are involved. Artifacts: artifacts.env (build.sh).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
DRY=0
if [ "${1:-}" = --dry-run ]; then DRY=1; shift; fi
RUN=${1:?usage: session.sh [--dry-run] RUN_NAME}
D=$HERE/runs/$RUN
mkdir -p "$D"
# shellcheck source=/dev/null
source "$HERE/artifacts.env"

BDF=0000:81:00.0 PORT=0000:80:01.1
REPEAT=${MB_REPEAT:-100}
A72_BASE=0x400120000
export FDEV_NAME=v80 FPGA_BDF=$BDF FPGA_JTAG_TARGET=XFL1EZVSAG4S FPGA_PART_HINT=xcv80
export COYOTE_NIX_IN_XILINX_DEVSHELL=1 COYOTE_NIX_XILINX_VERSION=2025.1 COYOTE_NIX_XILINX_VERSION_ACTIVE=2025.1
export COYOTE_NIX_HW_SERVER_PORT=3122 XILINX_LOCAL_USER_DATA=no COYOTE_NIX_BUILD_ROOT=$D/.build
cd "$D"
step() { printf '\n=== %s %s\n' "$(date -u +%FT%TZ)" "$*"; }
result() { printf '%s %s\n' "$1" "$2" | tee -a "$D/RESULTS.txt"; }
: > "$D/RESULTS.txt"

# ------------------------------------------------------------------ artifacts
step 0-artifacts
PY=$(grep -o '/nix/store/[^ ]*python3[^ ]*/bin/python3' "$BOOT" | head -1)
check_sha() { # FILE SHA256 NAME
  local got; got=$(sha256sum "$1" | cut -d' ' -f1)
  [ "$got" = "$2" ] && echo "sha256 ok  $3 $got" || { echo "sha256 BAD $3 $got != $2"; return 1; }
}
for f in "$PROGRAM_CLI" "$BOOT" "$REFERENCE" "$SIM_E2E" "$PY" "$CPIO" "$QEMU_AARCH64"; do test -x "$f" || { echo "not executable: $f"; exit 1; }; done
# fpgahog 0.5.0 lives on rose (checked in the hardware preflight)
for f in "$PDI" "$GOOD" "$BUNDLE/Image" "$BUNDLE/v80-coyote-apu-linux.dtb" "$BUNDLE/initramfs.cpio" \
         "$DECODER/bin/microblossom-a72" "$HERE/mb-run" "$HERE/mb-verify.sh" "$DRIVER_KO" \
         "$HERE/uart_cmd.py" "$HERE/vfpga_check.py"; do
  test -s "$f" || { echo "missing: $f"; exit 1; }
done
check_sha "$PDI" "$PDI_SHA256" boot-image
check_sha "$GOOD" "$GOOD_SHA256" restore-652nng
check_sha "$BUNDLE/initramfs.cpio" "$INITRAMFS_SHA256" initramfs
check_sha "$DECODER/bin/microblossom-a72" "$DECODER_SHA256" decoder
check_sha "$HERE/mb-run" "$MB_RUN_SHA256" mb-run
check_sha "$DRIVER_KO" "$DRIVER_SHA256" driver
echo "driver vermagic: $(modinfo -F vermagic "$DRIVER_KO")"
for s in $SETS; do
  v=$(echo "$s" | tr -c 'A-Za-z0-9\n' _)
  for f in cases.defects expected.txt graph.json decode.a72.log; do test -s "$BUNDLE/share/sets/$s/$f" || { echo "missing: set $s $f"; exit 1; }; done
  cmp "$BUNDLE/share/sets/$s/graph.json" "$BUNDLE/share/graph.json"
  cases_var=CASES_SHA256_$v expected_var=EXPECTED_SHA256_$v
  check_sha "$BUNDLE/share/sets/$s/cases.defects" "${!cases_var}" "cases $s"
  check_sha "$BUNDLE/share/sets/$s/expected.txt" "${!expected_var}" "expected $s"
done
# the initramfs (proven r09/r10 initramfs + an appended cpio) carries exactly
# these decoder, script and data files
extra=$BUNDLE/share/initramfs-extra.cpio
tail -c "$(stat -c %s "$extra")" "$BUNDLE/initramfs.cpio" | cmp - "$extra"
(cd "$D" && rm -rf cpio && mkdir cpio && cd cpio && "$CPIO" -idm --quiet < "$extra")
cmp "$D/cpio/usr/bin/microblossom-a72" "$DECODER/bin/microblossom-a72"
cmp "$D/cpio/usr/bin/mb-run" "$HERE/mb-run"
for s in $SETS; do cmp "$D/cpio/usr/share/microblossom/sets/$s/cases.defects" "$BUNDLE/share/sets/$s/cases.defects"; done
test -x "$D/cpio/usr/bin/a72_mmio_lat"
rm -rf "$D/cpio"
"$PY" -m py_compile "$HERE/uart_cmd.py" "$HERE/vfpga_check.py"
bash -n "$HERE/mb-verify.sh"; sh -n "$HERE/mb-run"; bash -n "$HERE/$(basename "$0")"
echo "expected vFPGA info words: $EXPECTED_INFO"
result ARTIFACTS PASS

# verify_set SET CAPTURE OUT: weights byte-exact against fusion-blossom and matchings
# identical to the simulated accelerator (same RTL)
verify_set() {
  "$HERE/mb-verify.sh" "$2" "$BUNDLE/share/sets/$1" "$REFERENCE" "$3" || return 1
  grep -q '^MATCHING_VS_SIM identical ' "$3/verify.txt"
}

if [ "$DRY" = 1 ]; then
  step dry-run-offline-chain
  # mb-run and the decoder exactly as packaged, the decoder under qemu-aarch64
  # and reaching the simulated vFPGA accelerator (same RTL, same folded window)
  # through the socket bridge instead of /dev/mem; then the host verification.
  dry_ok=1
  for s in $SETS; do
    sock=$(mktemp -u "${TMPDIR:-/tmp}/mb-dry.XXXXXX.sock")
    "$SIM_E2E" --serve "$sock" --workdir "$D/sim-$s" > "$D/sim-serve-$s.log" 2>&1 & serve_pid=$!
    trap 'kill $serve_pid 2>/dev/null || true' EXIT
    for _ in $(seq 1 900); do grep -q '^A72_BRIDGE ready' "$D/sim-serve-$s.log" && break; sleep 1; done
    grep -q '^A72_BRIDGE ready' "$D/sim-serve-$s.log" || { cat "$D/sim-serve-$s.log"; result DRY_SIM FAIL; exit 1; }
    mkdir -p "$D/bin" "$D/share/$s"
    printf '#!/bin/sh\nexec %s %s "$@"\n' "$QEMU_AARCH64" "$DECODER/bin/microblossom-a72" > "$D/bin/microblossom-a72"
    chmod +x "$D/bin/microblossom-a72"
    cp "$BUNDLE/share/sets/$s/cases.defects" "$D/share/$s/"
    PATH="$D/bin:$PATH" MICROBLOSSOM_MMIO_SOCKET="unix:$sock" MB_SHARE="$D/share/$s" MB_OUT="$D/mb-$s" \
      sh "$HERE/mb-run" "$A72_BASE" 2 > "$D/dry-capture-$s.txt" 2>&1 || true
    wait $serve_pid || true
    trap - EXIT
    if verify_set "$s" "$D/dry-capture-$s.txt" "$D/verify-$s"; then result "DRY_OFFLINE_CHAIN_$s" PASS
    else result "DRY_OFFLINE_CHAIN_$s" FAIL; dry_ok=0; fi
  done
  test "$dry_ok" = 1 || exit 1
  step dry-run-plan
  cat <<PLAN | tee "$D/plan.txt"
host $(hostname) (hardware runs require rose)
rose kernel == driver vermagic ($(modinfo -F vermagic "$DRIVER_KO" | cut -d' ' -f1)), coyote_driver not loaded; else refuse before the claim
sudo -n $HOG claim v80 2h "MicroBlossom A72 lattice surgery $RUN"           (trap: $HOG release v80)
$PROGRAM_CLI $PDI
remove $PORT; rescan pci0000:80 bus 80 until $BDF config space is live (120 s)
require root port DLActive+, BAR0/2/4 assigned
$PY $HERE/vfpga_check.py $BDF $EXPECTED_INFO
U-Boot 'Versal>' on the V80 UART (ttyUSB1-3, serial XFL1EZVSAG4S)
sudo -n $BOOT --bdf $BDF --tty <uart> --build $BUNDLE --log $D/uart-linux.log --mailbox 16
for s in $SETS: sudo -n $PY $HERE/uart_cmd.py <uart> $D/uart-decode-\$s.log 1200 'MB_SHARE=/usr/share/microblossom/sets/\$s MB_OUT=/tmp/mb-\$s mb-run $A72_BASE $REPEAT'
                $HERE/mb-verify.sh $D/decode-capture-\$s.txt $BUNDLE/share/sets/\$s $REFERENCE $D/verify-\$s  (+ MATCHING_VS_SIM identical)
sudo -n $PY $HERE/uart_cmd.py <uart> $D/uart-latency.log 300 'a72_mmio_lat $A72_BASE 20000' 
restore: $PROGRAM_CLI $GOOD; remove/rescan $PORT; sudo -n $HOG release v80
PLAN
  result DRY_RUN PASS
  exit 0
fi

# ----------------------------------------------------------------- hardware
[ "$(hostname -s)" = rose ] || { echo "this copy runs on rose"; exit 1; }
binding() { local l=/sys/bus/pci/devices/$1/driver; test -L "$l" && basename "$(readlink -f "$l")" || echo none; }
check_bindings() { test "$(binding $BDF)" = none && test "$(binding 0000:e1:00.0)" = "$E1_DRV"; }
DMESG_MARK=0
health() { # stop on AER / lockup / hung-task signs since the last mark
  sudo -n dmesg > "$D/dmesg-now.txt"
  tail -n +"$((DMESG_MARK + 1))" "$D/dmesg-now.txt" > "$D/dmesg-new-$1.txt"
  DMESG_MARK=$(wc -l < "$D/dmesg-now.txt")
  if grep -Ei 'AER|soft lockup|hung_task|blocked for more than|Uncorrect|pcieport.*error|Surprise' "$D/dmesg-new-$1.txt"; then
    echo "HOST TROUBLE after $1"; return 1; fi
}
rescan_port() { # remove 80:01.1 and rescan bus 80 until 81:00.0 answers (max $1 s)
  printf '1\n' | sudo -n tee /sys/bus/pci/devices/$PORT/remove >/dev/null
  local t0; t0=$(date +%s); ok=0
  while [ $(( $(date +%s) - t0 )) -lt "$1" ]; do
    printf '1\n' | sudo -n tee /sys/devices/pci0000:80/pci_bus/0000:80/rescan >/dev/null
    if test -e /sys/bus/pci/devices/$BDF && [ "$(sudo -n setpci -s 81:00.0 0.l)" != ffffffff ]; then ok=1; break; fi
    sleep 5
  done
  echo "rediscovery after $(( $(date +%s) - t0 )) s ok=$ok"
}
uart_pids=()
stop_uart() { for p in "${uart_pids[@]:-}"; do test -n "$p" && sudo -n kill "$p" 2>/dev/null || true; done; uart_pids=(); }
claimed=0
cleanup() {
  rc=$?; trap - EXIT; set +e
  stop_uart
  step cleanup rc=$rc
  sudo -n dmesg > "$D/dmesg-after.txt" 2>&1
  printf 'bindings-after: 81:00.0=%s e1:00.0=%s\n' "$(binding $BDF)" "$(binding 0000:e1:00.0)" | tee -a "$D/RESULTS.txt"
  if test "$claimed" = 1; then
    step restore-652nng
    if test "$(binding $BDF)" = none && test "$(binding 0000:e1:00.0)" = "$E1_DRV"; then
      "$PROGRAM_CLI" "$GOOD" > "$D/restore-program.log" 2>&1 && echo restore-program ok || echo 'ERROR restore program failed'
      sleep 15
      kids=$(ls -d /sys/devices/pci0000:80/$PORT/0000:??:??.? 2>/dev/null | xargs -rn1 basename || true)
      if [ -z "$kids" ] || [ "$kids" = "$BDF" ]; then rescan_port 60; fi
      sudo -n lspci -s 80:01.1 -vv | grep LnkSta: ; test -e /sys/bus/pci/devices/$BDF && echo "restore: 81:00.0 present" | tee -a "$D/RESULTS.txt" || { echo "RESTORE FAILED: 81:00.0 absent" | tee -a "$D/RESULTS.txt"; rc=2; }
    else echo "ERROR: bindings changed; skipping restore"; fi
    sudo -n "$HOG" release v80 && result CLAIM released || { echo 'ERROR: release failed'; rc=1; }
  fi
  sudo -n "$HOG" status 2>&1 | tee "$D/fpgahog-after.txt"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT; trap 'exit 143' TERM HUP

step 1-preflight
test -x "$HOG" || { result PREFLIGHT "REFUSED: fpgahog $HOG missing"; exit 1; }
case "$HOG" in *-fpgahog-runtime-0.5.0/*) ;; *) result PREFLIGHT "REFUSED: fpgahog $HOG is not 0.5.0"; exit 1 ;; esac
# The decode needs no host driver (the A72 drives the vFPGA; the host only reads BAR4
# through sysfs), but the session refuses unless the board's driver matches the
# running kernel, so a follow-up host access cannot load a stale module.
vm=$(modinfo -F vermagic "$DRIVER_KO" | cut -d' ' -f1)
test "$vm" = "$(uname -r)" || { result PREFLIGHT "REFUSED: driver vermagic $vm != running kernel $(uname -r)"; exit 1; }
if [ -d /sys/module/coyote_driver ]; then result PREFLIGHT "REFUSED: coyote_driver is loaded (another user?)"; exit 1; fi
E1_DRV=$(binding 0000:e1:00.0)
printf 'bindings-before: 81:00.0=%s e1:00.0=%s\n' "$(binding $BDF)" "$E1_DRV" | tee -a "$D/RESULTS.txt"
test "$(binding $BDF)" = none
test "$(readlink -f /sys/bus/pci/devices/$BDF)" = /sys/devices/pci0000:80/$PORT/$BDF
kids=$(ls -d /sys/devices/pci0000:80/$PORT/0000:??:??.? | xargs -n1 basename); echo "port children: $kids"; test "$kids" = "$BDF"
if sudo -n lsof /sys/bus/pci/devices/$BDF/resource* /dev/ttyUSB1 /dev/ttyUSB2 /dev/ttyUSB3 2>/dev/null | grep -v '^COMMAND'; then echo 'endpoint/tty in use'; exit 1; fi
for t in 1 2 3; do udevadm info -q property /dev/ttyUSB$t | grep -E 'ID_SERIAL=|ID_USB_INTERFACE_NUM'; done | tee "$D/tty-map.txt"
test "$(grep -c XFL1EZVSAG4S "$D/tty-map.txt")" = 3
sudo -n lspci -vv -s 81:00.0 > "$D/lspci-before.txt"; sudo -n lspci -vv -s 80:01.1 > "$D/lspci-port-before.txt"
sudo -n dmesg > "$D/dmesg-before.txt"; DMESG_MARK=$(wc -l < "$D/dmesg-before.txt")
sudo -n "$HOG" status 2>&1 | tee "$D/fpgahog-before.txt"
sudo -n "$HOG" claim v80 2h "MicroBlossom A72 lattice surgery $RUN"; claimed=1
result PREFLIGHT PASS

step uart-capture-start
for t in 1 2 3; do
  sudo -n stty -F /dev/ttyUSB$t 115200 raw -echo clocal -crtscts -hupcl
  sudo -n sh -c "exec cat /dev/ttyUSB$t > $D/uart-ttyUSB$t-program.log" & uart_pids+=($!)
done

step 2-program
check_bindings
if "$PROGRAM_CLI" "$PDI" 2>&1 | tee "$D/program.log"; then result PROGRAM PASS; else result PROGRAM FAIL; exit 1; fi
health program
sleep 20   # PLM/TF-A/U-Boot output lands on the UART capture

step 3-rediscover
check_bindings
test "$(ls -d /sys/devices/pci0000:80/$PORT/0000:??:??.? | xargs -n1 basename)" = "$BDF"
rescan_port 120
check_bindings
kids=$(ls -d /sys/devices/pci0000:80/$PORT/0000:??:??.? 2>/dev/null | xargs -rn1 basename || true); echo "port children: $kids"
sudo -n lspci -vv -s 81:00.0 > "$D/lspci-after.txt" 2>&1 || true; sudo -n lspci -vv -s 80:01.1 > "$D/lspci-port-after.txt"
health rediscover
test "$ok" = 1 && test "$kids" = "$BDF" || { result REDISCOVER FAIL; exit 1; }
grep -E 'LnkSta:' "$D/lspci-after.txt" "$D/lspci-port-after.txt"
grep -q 'DLActive+' "$D/lspci-port-after.txt" || { result REDISCOVER "FAIL (link not active)"; exit 1; }
mapfile -t res < /sys/bus/pci/devices/$BDF/resource
for b in 0 2 4; do read -r s e f <<< "${res[$b]}"; [ "$((s))" -gt 0 ] || { result REDISCOVER "FAIL (BAR$b unassigned)"; exit 1; }; done
result REDISCOVER PASS

step 3b-vfpga-identity
if sudo -n "$PY" "$HERE/vfpga_check.py" $BDF "$EXPECTED_INFO" 2>&1 | tee "$D/vfpga-check.log"; then
  result VFPGA_IDENTITY PASS; else result VFPGA_IDENTITY FAIL; exit 1; fi

step 4-first-light
sleep 5; stop_uart
for t in 1 2 3; do echo "--- ttyUSB$t: $(wc -c < "$D/uart-ttyUSB$t-program.log") B"; tr -d '\r' < "$D/uart-ttyUSB$t-program.log" | tail -20; done
TTY=""
for t in 1 2 3; do grep -q 'Versal>' "$D/uart-ttyUSB$t-program.log" && TTY=/dev/ttyUSB$t; done
if [ -z "$TTY" ]; then   # banner printed before the capture settled: poke each port
  for t in 1 2 3; do
    sudo -n "$PY" - /dev/ttyUSB$t >> "$D/uart-probe.log" 2>&1 <<'EOF' && TTY=/dev/ttyUSB$t && break
import os, sys, select, time
fd = os.open(sys.argv[1], os.O_RDWR | os.O_NOCTTY); os.write(fd, b"\r"); buf = b""; end = time.time() + 3
while time.time() < end:
    if select.select([fd], [], [], 0.2)[0]: buf += os.read(fd, 4096)
print(sys.argv[1], repr(buf[-200:])); sys.exit(0 if b"Versal>" in buf else 1)
EOF
  done
fi
echo "U-Boot console: ${TTY:-none}" | tee -a "$D/RESULTS.txt"
test -n "$TTY" || { result FIRST_LIGHT "FAIL (no U-Boot prompt on any V80 UART)"; exit 1; }
result FIRST_LIGHT PASS

step 5-linux
check_bindings
if sudo -n "$BOOT" --bdf $BDF --tty "$TTY" --build "$BUNDLE" --log "$D/uart-linux.log" --mailbox 16 2>&1 | tee "$D/boot.log"; then
  result LINUX PASS; else result LINUX FAIL; health linux || true; exit 1; fi
health linux

step 6-decode
sudo -n "$PY" "$HERE/uart_cmd.py" "$TTY" "$D/uart-cpus.log" 60 "cat /proc/cpuinfo | grep -c ^processor" > "$D/cpus.txt" 2>&1 || true
decode_ok=1
for s in $SETS; do
  sudo -n "$PY" "$HERE/uart_cmd.py" "$TTY" "$D/uart-decode-$s.log" 1200 \
    "MB_SHARE=/usr/share/microblossom/sets/$s MB_OUT=/tmp/mb-$s mb-run $A72_BASE $REPEAT" > "$D/decode-capture-$s.txt" 2>&1 \
    || { result "DECODE_$s" "FAIL (console)"; tail -40 "$D/decode-capture-$s.txt"; decode_ok=0; continue; }
  health "decode-$s"
  if verify_set "$s" "$D/decode-capture-$s.txt" "$D/verify-$s"; then
    result "DECODE_$s" "PASS (weights byte-exact vs fusion-blossom, matchings identical to the RTL simulation)"
  else result "DECODE_$s" FAIL; decode_ok=0; fi
  grep -E '^A72_LATENCY ' "$D/verify-$s/decode.log" | sed "s/^/$s /" | tee -a "$D/RESULTS.txt" || true
done
test "$decode_ok" = 1 && result DECODE PASS || result DECODE FAIL

step 7-mmio-latency
sudo -n "$PY" "$HERE/uart_cmd.py" "$TTY" "$D/uart-latency.log" 300 "a72_mmio_lat $A72_BASE 20000" \
  2>&1 | tee "$D/mmio-latency.txt" || true
grep -E 'read_ns|p50' "$D/mmio-latency.txt" | tee -a "$D/RESULTS.txt" || true
health latency
grep -q '^DECODE PASS' "$D/RESULTS.txt"
step done
