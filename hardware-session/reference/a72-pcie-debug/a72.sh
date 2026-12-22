#!/usr/bin/env bash
# A72 hardware test with a given APU PDI (usage: a72.sh <run> <pdi>); always restores the 652nng shell at exit.
set -euo pipefail
G=/home/theo/research/qshell-project/.build/a72/hw-amy-2026-12-20/gcroots
D=/home/theo/research/qshell-project/.build/a72/pcie-debug/runs/$1; mkdir -p "$D"
GOOD=/nix/store/652nng2vgyl5q94v799j808z5hs4aixx-qshell-v80-shell-0.1.0/bitstreams/cyt_top.pdi
PROGRAM_CLI=$(readlink -f $G/r0)/bin/program-cli
HOG=$(readlink -f $G/r1)/bin/fpgahog
BOOT=$(readlink -f $G/r2)/bin/coyote-v80-apu-boot
BUNDLE=$(readlink -f $G/r3)
PDI=$2
PY=$(grep -o '/nix/store/[^ ]*python3[^ ]*/bin/python3' "$BOOT" | head -1)
BDF=0000:81:00.0 PORT=0000:80:01.1
export FDEV_NAME=v80 FPGA_BDF=$BDF FPGA_JTAG_TARGET=XFL1A3A2MN3U FPGA_PART_HINT=xcv80
export COYOTE_NIX_IN_XILINX_DEVSHELL=1 COYOTE_NIX_XILINX_VERSION=2025.1 COYOTE_NIX_XILINX_VERSION_ACTIVE=2025.1
export COYOTE_NIX_HW_SERVER_PORT=3122 XILINX_LOCAL_USER_DATA=no COYOTE_NIX_BUILD_ROOT=$D/.build
cd "$D"
step() { printf '\n=== %s %s\n' "$(date -u +%FT%TZ)" "$*"; }
result() { printf '%s %s\n' "$1" "$2" | tee -a "$D/RESULTS.txt"; }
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
uart_pids=()
stop_uart() { for p in "${uart_pids[@]:-}"; do test -n "$p" && sudo -n kill "$p" 2>/dev/null || true; done; uart_pids=(); }
claimed=0
cleanup() {
  rc=$?; trap - EXIT; set +e
  stop_uart
  step cleanup rc=$rc
  sudo -n dmesg > "$D/dmesg-after.txt" 2>&1
  printf 'bindings-after: 81:00.0=%s e1:00.0=%s\n' "$(binding $BDF)" "$(binding 0000:e1:00.0)" | tee -a "$D/RESULTS.txt"
  lsmod | grep -i coyote | tee "$D/lsmod-after.txt"
  if test "$claimed" = 1; then
    step restore-652nng
    if test "$(binding $BDF)" = none && test "$(binding 0000:e1:00.0)" = "$E1_DRV"; then
      "$PROGRAM_CLI" "$GOOD" > "$D/restore-program.log" 2>&1 && echo restore-program ok || echo 'ERROR restore program failed'
      sleep 15
      kids=$(ls -d /sys/devices/pci0000:80/$PORT/0000:??:??.? 2>/dev/null | xargs -rn1 basename || true)
      if [ -z "$kids" ] || [ "$kids" = "$BDF" ]; then
        printf '1\n' | sudo -n tee /sys/bus/pci/devices/$PORT/remove >/dev/null
        for i in $(seq 1 12); do printf '1\n' | sudo -n tee /sys/devices/pci0000:80/pci_bus/0000:80/rescan >/dev/null
          test -e /sys/bus/pci/devices/$BDF && [ "$(sudo -n setpci -s 81:00.0 0.l)" != ffffffff ] && break; sleep 5; done
      fi
      sudo -n lspci -s 80:01.1 -vv | grep LnkSta: ; test -e /sys/bus/pci/devices/$BDF && echo "restore: 81:00.0 present" | tee -a "$D/RESULTS.txt" || { echo "RESTORE FAILED: 81:00.0 absent" | tee -a "$D/RESULTS.txt"; rc=2; }
    else echo "ERROR: bindings changed; skipping restore"; fi
  fi
  if test "$claimed" = 1; then sudo -n "$HOG" release v80 && result CLAIM released || { echo 'ERROR: release failed'; rc=1; }; fi
  sudo -n "$HOG" status 2>&1 | tee "$D/fpgahog-after.txt"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT; trap 'exit 143' TERM HUP

step 1-preflight
: > "$D/RESULTS.txt"
E1_DRV=$(binding 0000:e1:00.0)
printf 'bindings-before: 81:00.0=%s e1:00.0=%s\n' "$(binding $BDF)" "$E1_DRV" | tee -a "$D/RESULTS.txt"
test "$(binding $BDF)" = none
test "$(readlink -f /sys/bus/pci/devices/$BDF)" = /sys/devices/pci0000:80/$PORT/$BDF
kids=$(ls -d /sys/devices/pci0000:80/$PORT/0000:??:??.? | xargs -n1 basename); echo "port children: $kids"; test "$kids" = "$BDF"
if sudo -n lsof /sys/bus/pci/devices/$BDF/resource* /dev/ttyUSB1 /dev/ttyUSB2 /dev/ttyUSB3 2>/dev/null | grep -v '^COMMAND'; then echo 'endpoint/tty in use'; exit 1; fi
for t in 1 2 3; do udevadm info -q property /dev/ttyUSB$t | grep -E 'ID_SERIAL=|ID_USB_INTERFACE_NUM'; done | tee "$D/tty-map.txt"
test "$(grep -c XFL1A3A2MN3U "$D/tty-map.txt")" = 3
sudo -n lspci -vv -s 81:00.0 > "$D/lspci-before.txt"; sudo -n lspci -vv -s 80:01.1 > "$D/lspci-port-before.txt"
sudo -n dmesg > "$D/dmesg-before.txt"; DMESG_MARK=$(wc -l < "$D/dmesg-before.txt"); tail -40 "$D/dmesg-before.txt"
sha256sum "$PDI" | tee "$D/pdi.sha256"
sudo -n "$HOG" status 2>&1 | tee "$D/fpgahog-before.txt"
sudo -n "$HOG" claim v80 2h "A72 test $1"; claimed=1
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
sleep 20   # let PLM/APU boot output land on the UART capture

step 3-rediscover
check_bindings
test "$(ls -d /sys/devices/pci0000:80/$PORT/0000:??:??.? | xargs -n1 basename)" = "$BDF"
printf '1\n' | sudo -n tee /sys/bus/pci/devices/$PORT/remove >/dev/null
t0=$(date +%s); ok=0
while [ $(( $(date +%s) - t0 )) -lt 120 ]; do
  printf '1\n' | sudo -n tee /sys/devices/pci0000:80/pci_bus/0000:80/rescan >/dev/null
  if test -e /sys/bus/pci/devices/$BDF && [ "$(sudo -n setpci -s 81:00.0 0.l)" != ffffffff ]; then ok=1; break; fi
  sleep 5
done
echo "rediscovery after $(( $(date +%s) - t0 )) s ok=$ok"
check_bindings
kids=$(ls -d /sys/devices/pci0000:80/$PORT/0000:??:??.? 2>/dev/null | xargs -rn1 basename || true); echo "port children: $kids"
sudo -n lspci -vv -s 81:00.0 > "$D/lspci-after.txt" 2>&1 || true; sudo -n lspci -vv -s 80:01.1 > "$D/lspci-port-after.txt"
cat /sys/bus/pci/devices/$BDF/resource > "$D/resources-after.txt" 2>/dev/null || true
health rediscover
test "$ok" = 1 && test "$kids" = "$BDF" || { result REDISCOVER FAIL; exit 1; }
grep -q 'LnkSta:.*Speed' "$D/lspci-after.txt"; grep -E 'LnkSta:' "$D/lspci-after.txt" "$D/lspci-port-after.txt"
grep -q 'DLActive+' "$D/lspci-port-after.txt" || { result REDISCOVER "FAIL (link not active)"; exit 1; }
mapfile -t res < /sys/bus/pci/devices/$BDF/resource
for b in 0 2 4; do read -r s e f <<< "${res[$b]}"; [ "$((s))" -gt 0 ] || { result REDISCOVER "FAIL (BAR$b unassigned)"; exit 1; }; done
result REDISCOVER PASS

step 4-first-light
sleep 5; stop_uart
for t in 1 2 3; do echo "--- ttyUSB$t: $(wc -c < "$D/uart-ttyUSB$t-program.log") B"; tr -d '\r' < "$D/uart-ttyUSB$t-program.log" | tail -30; done
TTY=""
for t in 1 2 3; do grep -q 'Versal>' "$D/uart-ttyUSB$t-program.log" && TTY=/dev/ttyUSB$t; done
# If U-Boot banner was printed before capture settled, poke each port for the prompt.
if [ -z "$TTY" ]; then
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
if sudo -n "$BOOT" --bdf $BDF --tty "$TTY" --build "$BUNDLE" --log "$D/uart-linux.log" --selftest --mailbox 16 2>&1 | tee "$D/boot.log"; then
  result LINUX_SELFTEST PASS; else result LINUX_SELFTEST FAIL; health linux || true; exit 1; fi
health linux

step 6-latency
sudo -n "$PY" - "$TTY" "$D/uart-latency.log" <<'EOF' 2>&1 | tee "$D/latency.log"
import os, sys, select, time
fd = os.open(sys.argv[1], os.O_RDWR | os.O_NOCTTY); log = open(sys.argv[2], "ab")
def run(cmd, t=120):
    os.write(fd, cmd.encode() + b"\r"); buf = b""; end = time.time() + t
    while time.time() < end:
        if select.select([fd], [], [], 0.2)[0]:
            b = os.read(fd, 4096); buf += b; log.write(b); log.flush()
            if buf.rstrip().endswith(b"#") and b"coyote-a72:" in buf.splitlines()[-1]: break
    print(buf.decode(errors="replace").replace("\r", ""))
run("")
run("a72_mmio_lat 0x400120000 20000")
run("a72_mmio_lat 0x400120000 100000")
run("a72_mmio_lat 0x01F00000 20000")
EOF
grep -q 'read_ns' "$D/latency.log" && result LATENCY PASS || { result LATENCY FAIL; exit 1; }
health latency
step done
