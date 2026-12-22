#!/usr/bin/env bash
# A72 + QShell slots hardware session on a V80 (81:00.0 behind 80:01.1).
#
#   session_a72.sh [--dry-run] <session-dir>     (session-dir holds plan.json from prepare_a72.py)
#
# A plan from `prepare_a72.py --early` (shell only, no app package) runs H1, then
#   E1  the A72 reads the shell registers and each slot's two TLB windows (Coyote's
#       MMU answers them; never a slot's user window, which the slot apps tie off,
#       nor its cnfg window, which EN_AVX ties off)
#   E2  static-clock gate, driver, control status; the A72 reads QShell's control
#       identity words; host-driven d3 in slot 0 (the gateway), byte-exact
#   E3  slot 0 is reloaded with its d3 partial while the A72 polls the TLB windows of
#       slots 1 and 2; then d3 in slot 0 again, byte-exact, and the A72 still answers
#
# H1  program the A72 shell boot image, rescan 80:01.1, link + BARs; U-Boot on the V80
#     UART; push Linux (coyote-v80-apu-boot --mailbox 16: shared-DDR only, never a
#     slot window)
# H2  static-clock gate, insert coyote_driver, A72 still answers on its console;
#     host-driven d3 / d9 / loopback in slots 0 / 1 / 2, byte-exact
# H3  load MicroBlossom into slot 2; host reads its identity words; the A72 decodes
#     (mb-run) byte-exact vs fusion-blossom, MMIO latency; slots 0+1 byte-exact
# H4  live swaps in slot 2 while the host drives d3 in slot 0 and d9 in slot 1: one
#     long byte-exact batch on slots 0+1 spans each reconfiguration
#     (MicroBlossom -> loopback, then loopback -> MicroBlossom); after the first,
#     d3/d9/loopback byte-exact; after the second, MicroBlossom identity and an
#     A72 decode byte-exact
# Cleanup (EXIT trap): unload our driver, program 652nng, rescan, release the claim.
#
# Neither the host nor the A72 reads a slot window unless that slot was just loaded
# with MicroBlossom: QShell/Helios slot apps tie their control port off, and a read
# there never completes. Stops at the first failure or host trouble.
#
# --dry-run (any host, no board): checks every artifact, hash and fixture, runs
# the timing gate and prints the hardware commands instead of running them.
set -euo pipefail
DRY=0
if [ "${1:-}" = --dry-run ]; then DRY=1; shift; fi
S=$(realpath "${1:?usage: session_a72.sh [--dry-run] <session-dir>}")
PLAN=$S/plan.json
HERE=$(dirname "$(realpath "$0")")
test -r "$PLAN"
SUFFIX=""; if [ $DRY = 1 ]; then SUFFIX=-dry; fi
RUN=$S/run-$(date -u +%Y%m%dT%H%M%SZ)$SUFFIX
mkdir "$RUN"
exec > >(tee -a "$RUN/session.log") 2>&1

PY=$(sed -n 's/.*"python": "\(.*\)".*/\1/p' "$PLAN" | head -1)
pj() { "$PY" -c 'import json,sys; p=json.load(open(sys.argv[1])); v=eval(sys.argv[2]); print(v if isinstance(v,str) else json.dumps(v))' "$PLAN" "$1"; }
pjl() { "$PY" -c 'import json,sys; p=json.load(open(sys.argv[1])); [print(x) for x in eval(sys.argv[2])]' "$PLAN" "$1"; }
pj_file() { "$PY" -c 'import json,sys; p=json.load(open(sys.argv[1])); v=eval(sys.argv[2]); print(v if isinstance(v,str) else json.dumps(v))' "$1" "$2"; }
export PATH="$(pj 'p["tools"]["utils"]'):$PATH"
BDF=$(pj 'p["board"]["bdf"]'); PORT=$(pj 'p["board"]["root_port"]')
QSHELL=$(pj 'p["tools"]["qshell"]'); PROGRAM_CLI=$(pj 'p["tools"]["program_cli"]'); HOG=$(pj 'p["tools"]["fpgahog"]')
RECONF=$(pj 'p["tools"]["reconfigure_app"]'); HUGE=$(pj 'p["tools"]["set_hugepages"]'); BOOT=$(pj 'p["tools"]["boot"]')
KO=$(pj 'p["driver"]["ko"]'); MOD=$(pj 'p["driver"]["name"]')
SHELL_PDI=$(pj 'p["shell"]["pdi"]'); SHELL_PKG=$(pj 'p["shell"]["package"]'); RESTORE_PDI=$(pj 'p["restore"]["pdi"]')
BUNDLE=$(pj 'p["a72"]["bundle"]'); REFERENCE=$(pj 'p["a72"]["reference"]'); MB_VERIFY=$(pj 'p["a72"]["mb_verify"]')
UART_CMD=$(pj 'p["a72"]["uart_cmd"]'); MB_SLOT=$(pj 'str(p["a72"]["slot"])'); A72_BASE=$(pj 'p["a72"]["base"]')
MB_HOST_OFFSET=$(pj 'p["a72"]["host_offset"]'); MB_INFO=$(pj 'p["a72"]["expected_info"]')
MB_REPEAT=$(pj 'str(p["a72"]["repeat"])'); MB_SWAP_REPEAT=$(pj 'str(p["a72"]["swap_repeat"])')
MULTI=$(dirname "$(pjl 'list(p["helper_scripts"])' | grep timing_gate.py)")
export FDEV_NAME=$(pj 'p["board"]["fdev_name"]') FPGA_BDF=$BDF FPGA_JTAG_TARGET=$(pj 'p["board"]["jtag_target"]')
export FPGA_PART_HINT=$(pj 'p["board"]["part_hint"]')
export COYOTE_NIX_IN_XILINX_DEVSHELL=1 COYOTE_NIX_XILINX_VERSION=2025.1 COYOTE_NIX_XILINX_VERSION_ACTIVE=2025.1
export COYOTE_NIX_HW_SERVER_PORT=3122 XILINX_LOCAL_USER_DATA=no COYOTE_NIX_BUILD_ROOT=$RUN/.build
export COYOTE_DEVICE_PREFIX=coyote_fpga
cd "$RUN"

step() { printf '\n=== %s %s\n' "$(date -u +%FT%TZ)" "$*"; }
checked() { printf '%s %s\n' "$1" "${*:2}" | tee -a "$RUN/RESULTS.txt"; }
result() { local tag=""; if [ $DRY = 1 ]; then tag=" [dry-run: not executed]"; fi; printf '%s %s%s\n' "$1" "${*:2}" "$tag" | tee -a "$RUN/RESULTS.txt"; }
hw() { if [ $DRY = 1 ]; then printf 'DRY:'; printf ' %q' "$@"; printf '\n'; else "$@"; fi; }
root() { hw sudo -n env COYOTE_DEVICE_PREFIX="$COYOTE_DEVICE_PREFIX" "$@"; }
binding() { local l=/sys/bus/pci/devices/$1/driver; test -L "$l" && basename "$(readlink -f "$l")" || echo none; }
kids() { ls -d /sys/devices/pci0000:80/$PORT/0000:??:??.? 2>/dev/null | xargs -rn1 basename || true; }

DMESG_MARK=0
health() {
  [ $DRY = 1 ] && return 0
  local now=$RUN/dmesg-now-$BASHPID.txt
  sudo -n dmesg > "$now"
  tail -n +"$((DMESG_MARK + 1))" "$now" > "$RUN/dmesg-$1.txt"
  DMESG_MARK=$(wc -l < "$now")
  if grep -Ei 'AER|soft lockup|hard LOCKUP|hung_task|blocked for more than|Uncorrect|pcieport.*error|Surprise|DMAR|IOMMU fault|BUG:|Oops' "$RUN/dmesg-$1.txt"; then
    result HOST_TROUBLE "after $1"; return 1; fi
}
E1_DRV=""
foreign_unchanged() {
  local f
  for f in $(pjl 'p["board"]["foreign_bdfs"]'); do
    test "$(binding "$f")" = "$E1_DRV" || { echo "ERROR: $f binding changed"; return 1; }
  done
}
foreign_users() {
  [ $DRY = 1 ] && return 0
  if sudo -n lsof /sys/bus/pci/devices/$BDF/resource* /dev/${COYOTE_DEVICE_PREFIX}* 2>/dev/null | grep -v '^COMMAND'; then
    echo "ERROR: endpoint or Coyote device nodes in use by another process"; return 1; fi
}

claimed=0; our_driver=0; programmed=0; bg_pids=(); FOREIGN_BOUND=0
cleanup() {
  local rc=$? ok p
  trap - EXIT; set +e
  step "cleanup rc=$rc"
  touch "$RUN/stop-traffic"
  for p in "${bg_pids[@]:-}"; do test -n "$p" && timeout 300 tail --pid="$p" -f /dev/null; done
  restore_ok=1
  if [ "$our_driver" = 1 ] && [ -d /sys/module/$MOD ]; then
    ok=1
    for b in /sys/bus/pci/drivers/$MOD/????:??:??.?; do test ! -e "$b" || test "${b##*/}" = "$BDF" || ok=0; done
    if [ $ok = 1 ] && root timeout 60 rmmod "$MOD"; then result UNLOAD "PASS (cleanup)"; our_driver=0
    else result UNLOAD "FAIL (cleanup): driver left loaded; NOT reprogramming"; restore_ok=0; rc=1; fi
  fi
  if [ "$FOREIGN_BOUND" = 1 ]; then restore_ok=0; result RESTORE "SKIPPED: a foreign driver holds $BDF; manual recovery by its owner"; rc=2; fi
  if [ "$claimed" = 1 ] && [ "$programmed" = 1 ] && [ $restore_ok = 1 ]; then
    if [ "$(binding $BDF)" = none ] && foreign_unchanged && health pre-restore; then
      step restore-652nng
      if program_and_rescan "$RESTORE_PDI" restore; then result RESTORE PASS; else result RESTORE "FAIL: manual recovery"; rc=2; fi
    else result RESTORE "SKIPPED: bindings changed or host trouble; manual recovery needed"; rc=2; fi
  fi
  if [ $DRY = 0 ] && [ "$claimed" = 1 ]; then sudo -n dmesg > "$RUN/dmesg-after.txt" 2>&1; fi
  printf 'bindings-after: %s=%s e1=%s\n' "$BDF" "$(binding $BDF)" "$(binding 0000:e1:00.0)" | tee -a "$RUN/RESULTS.txt"
  if [ "$claimed" = 1 ]; then
    if hw sudo -n "$HOG" release v80; then result CLAIM released; else result CLAIM "RELEASE FAILED: release manually"; rc=1; fi
  fi
  result SESSION "exit $rc"
  exit "$rc"
}
trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM HUP

program_and_rescan() { # $1 pdi, $2 label
  local pdi=$1 t0 ok
  test "$(binding $BDF)" = none || { result "PROGRAM_$2" "REFUSED: $BDF bound"; return 1; }
  foreign_unchanged || return 1
  programmed=1
  hw "$PROGRAM_CLI" "$pdi" > "$RUN/program-$2.log" 2>&1 || { tail -20 "$RUN/program-$2.log"; result "PROGRAM_$2" FAIL; return 1; }
  health "program-$2" || return 1
  [ $DRY = 1 ] || sleep 20   # PLM, TF-A and U-Boot reach the UART capture
  local k; k=$(kids); test -z "$k" -o "$k" = "$BDF" || { result "PROGRAM_$2" "REFUSED: unexpected devices behind $PORT: $k"; return 1; }
  printf '1\n' | hw sudo -n tee /sys/bus/pci/devices/$PORT/remove >/dev/null
  if [ $DRY = 1 ]; then echo "DRY: rescan bus 80 until $BDF config space answers (120 s)"; result "LINK_$2" "DRY"; return 0; fi
  t0=$(date +%s); ok=0
  while [ $(( $(date +%s) - t0 )) -lt 120 ]; do
    printf '1\n' | sudo -n tee /sys/devices/pci0000:80/pci_bus/0000:80/rescan >/dev/null
    if test -e /sys/bus/pci/devices/$BDF && [ "$(sudo -n setpci -s ${BDF#0000:} 0.l)" != ffffffff ]; then ok=1; break; fi
    sleep 5
  done
  sudo -n lspci -vv -s "$PORT" > "$RUN/port-$2.txt"; sudo -n lspci -vv -s "$BDF" > "$RUN/endpoint-$2.txt" 2>&1 || true
  health "rescan-$2" || return 1
  # A rescan may let another user's driver (e.g. one bound to the U280) probe the V80.
  # Never unbind it: stop, leave the board as it is and release the claim.
  local b; b=$(binding $BDF)
  if [ "$b" != none ]; then result "FOREIGN_DRIVER_$2" "STOP: $BDF bound to $b after the rescan; not unbinding"; FOREIGN_BOUND=1; return 1; fi
  foreign_unchanged || return 1
  test $ok = 1 && test "$(kids)" = "$BDF" || { result "LINK_$2" "FAIL (endpoint absent)"; return 1; }
  grep -q 'DLActive+' "$RUN/port-$2.txt" || { result "LINK_$2" "FAIL (DLActive-)"; return 1; }
  local res b s e f; mapfile -t res < /sys/bus/pci/devices/$BDF/resource
  for b in 0 2 4; do read -r s e f <<< "${res[$b]}"; [ "$((s))" -gt 0 ] && [ "$((e))" -gt "$((s))" ] || { result "LINK_$2" "FAIL (BAR$b unassigned)"; return 1; }; done
  result "LINK_$2" "PASS $(grep -oE 'LnkSta:[^,]*, Width x[0-9]+' "$RUN/port-$2.txt" | head -1)"
}

gate() { # $1 package, $2 label
  if "$PY" -I "$MULTI/timing_gate.py" "$1" --json "$RUN/gate-$2.json" > /dev/null; then
    checked "GATE_$2" "PASS 333MHz WNS $(pj_file "$RUN/gate-$2.json" 'p["static"]["wns"]')"
  else
    checked "GATE_$2" "REJECT $(pj_file "$RUN/gate-$2.json" 'p.get("reasons", p.get("error"))')"; return 1
  fi
  local w; w=$(pj_file "$RUN/gate-$2.json" 'p["warnings"]')
  [ "$w" = "[]" ] || checked "TIMING_WARNING_$2" "$w"
}

reconfigure() { # $1 region, $2 app
  local pdi sum
  pdi=$(pj "[c for c in p['catalogue'] if c['region']==$1 and c['app']=='$2'][0]['pdi']")
  sum=$(pj "[c for c in p['catalogue'] if c['region']==$1 and c['app']=='$2'][0]['sha256']")
  echo "$sum  $pdi" | sha256sum -c --quiet - || { result RECONFIGURE "REFUSED: hash mismatch $pdi"; return 1; }
  root timeout 120 "$RECONF" --device 0 --vfpga "$1" "$pdi" || { result RECONFIGURE "FAIL region $1 $2"; return 1; }
  health "reconfigure-$1-$2" || return 1
  result "RECONFIGURE_$1" "PASS $2"
}

mixed() { # $1 manifest key, $2 output label, extra args...
  local m=$S/$(pj "p['manifests']['$1']") o=$RUN/$2.jsonl
  root timeout 120 "$QSHELL" mixed-replay --manifest "$m" --packed-return --output "$o" "${@:3}" \
    || { result "$2" "FAIL (qshell exit; data mismatch or timeout)"; health "$2"; return 1; }
  health "$2" || return 1
  [ $DRY = 1 ] && return 0
  "$PY" -I "$MULTI/check_results.py" mixed "$o" "$m" > "$RUN/$2.check.json"
  "$PY" -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["byte_exact"] else 1)' "$RUN/$2.check.json" \
    || { result "$2" "FAIL byte-exact"; return 1; }
  result "$2" "PASS byte-exact $(pj_file "$RUN/$2.check.json" 'p["records"]') records"
}

insert_driver() { # static-clock gate already passed; checks repeated at the insert
  test "$(binding $BDF)" = none || { result DRIVER "REFUSED: $BDF bound"; return 1; }
  foreign_unchanged || return 1
  foreign_users || return 1
  if [ -d /sys/module/$MOD ]; then result DRIVER "REFUSED: module $MOD already loaded (another user?)"; return 1; fi
  test "$(modinfo -F vermagic "$KO" | cut -d' ' -f1)" = "$(uname -r)" || [ $DRY = 1 ] || { result DRIVER "REFUSED: vermagic != $(uname -r)"; return 1; }
  our_driver=1
  root timeout 60 insmod "$KO" || { result DRIVER "FAIL insmod"; health insmod; return 1; }
  if [ $DRY = 0 ]; then
    local i; for i in $(seq 50); do [ "$(binding $BDF)" = "$MOD" ] && break; sleep 0.2; done
    [ "$(binding $BDF)" = "$MOD" ] || { result DRIVER "FAIL: not bound"; return 1; }
  fi
  health insmod; foreign_unchanged || return 1
  result DRIVER PASS
}

TTY=""
a72() { # $1 log label, $2 timeout s, commands...: run on the A72 console
  if [ $DRY = 1 ]; then printf 'DRY: a72[%s]:' "$1"; printf ' %q' "${@:3}"; printf '\n'; return 0; fi
  sudo -n "$PY" "$UART_CMD" "$TTY" "$RUN/uart-$1.log" "$2" "${@:3}" > "$RUN/a72-$1.txt" 2>&1
}
a72_alive() { # $1 label: Linux on the A72 still answers
  a72 "alive-$1" 30 'cat /proc/uptime' || { result "A72_ALIVE_$1" FAIL; return 1; }
  result "A72_ALIVE_$1" "PASS $(tr -d '\r' < "$RUN/a72-alive-$1.txt" 2>/dev/null | grep -E '^[0-9]+\.[0-9]+ ' | head -1)"
}
mb_verify() { # $1 capture label
  [ $DRY = 1 ] && return 0
  "$MB_VERIFY" "$RUN/a72-$1.txt" "$BUNDLE/share" "$REFERENCE" "$RUN/verify-$1" \
    && result "MB_$1" "PASS byte-exact vs fusion-blossom $(grep -E '^A72_LATENCY ' "$RUN/verify-$1/decode.log" | head -2 | tr '\n' ' ')" \
    || { result "MB_$1" FAIL; return 1; }
}

# ---------------------------------------------------------------- preflight
step preflight
: > "$RUN/RESULTS.txt"
"$PY" - "$PLAN" "$S" "$HERE" "$DRY" <<'EOF'
import hashlib, json, sys
from pathlib import Path
plan, s, here = json.load(open(sys.argv[1])), Path(sys.argv[2]), Path(sys.argv[3])
def sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()
checks = [(plan["shell"]["pdi"], plan["shell"]["pdi_sha256"]), (plan["restore"]["pdi"], plan["restore"]["pdi_sha256"]),
          (plan["driver"]["ko"], plan["driver"]["sha256"])]
checks += [(c["pdi"], c["sha256"]) for c in plan["catalogue"]]
checks += [(s / f, h) for f, h in plan["files"].items()]
checks += [(here / n, h) for n, h in plan["scripts"].items()]
checks += list(plan["helper_scripts"].items())
bad = [str(p) for p, h in checks if sha(p) != h]
dry = sys.argv[-1] == "1"
for k, t in plan["tools"].items():
    if dry and k in plan.get("host_only_tools", []):
        continue
    assert Path(t).exists(), t
print(f"verified {len(checks)} artifact hashes; mismatches: {bad}")
sys.exit(1 if bad else 0)
EOF
checked PREFLIGHT_HASHES PASS
bash -n "$MB_VERIFY"; "$PY" -m py_compile "$UART_CMD" "$HERE/vfpga_check_slot.py"
if [ $DRY = 0 ]; then
  HOST=$(pj 'p["board"]["host"]')
  test "$(hostname -s)" = "$HOST" || { echo "not on $HOST"; exit 1; }
  for t in $(pj '" ".join(p["board"]["ttys"])'); do
    udevadm info -q property "$t" | grep -q "ID_SERIAL=.*$FPGA_JTAG_TARGET" || { result PREFLIGHT "REFUSED: $t is not the V80 ($FPGA_JTAG_TARGET)"; exit 1; }
    if sudo -n lsof "$t" 2>/dev/null | grep -v '^COMMAND'; then result PREFLIGHT "REFUSED: $t in use"; exit 1; fi
  done
  vm=$(modinfo -F vermagic "$KO" | cut -d' ' -f1)
  test "$vm" = "$(uname -r)" || { result PREFLIGHT "REFUSED: driver vermagic $vm != running kernel $(uname -r)"; exit 1; }
  E1_DRV=$(binding 0000:e1:00.0)
  E1_MOD=$( [ "$E1_DRV" != none ] && basename "$(readlink -f /sys/bus/pci/drivers/$E1_DRV/module 2>/dev/null)" || echo none)
  printf 'bindings-before: %s=%s e1=%s (module %s)\n' "$BDF" "$(binding $BDF)" "$E1_DRV" "$E1_MOD" | tee -a "$RUN/RESULTS.txt"
  test "$(binding $BDF)" = none || { echo "81:00.0 is bound; refusing"; exit 1; }
  if [ "$E1_MOD" = "$MOD" ] || [ -d /sys/module/$MOD ]; then
    result PREFLIGHT "REFUSED: module $MOD is loaded (e1 user?); need a renamed driver or coordination"; exit 1; fi
  test "$(readlink -f /sys/bus/pci/devices/$BDF)" = "/sys/devices/pci0000:80/$PORT/$BDF"
  test "$(kids)" = "$BDF"
  foreign_users
  sudo -n dmesg > "$RUN/dmesg-before.txt"; DMESG_MARK=$(wc -l < "$RUN/dmesg-before.txt")
  sudo -n "$HOG" status 2>&1 | tee "$RUN/fpgahog-before.txt"
else
  E1_DRV=$(binding 0000:e1:00.0)
fi
result PREFLIGHT PASS

step timing-gate
GATE_OK=1; gate "$SHELL_PKG" shell || GATE_OK=0
if [ $GATE_OK = 0 ] && [ $DRY = 0 ]; then echo "static clock not clean: refusing before claim"; exit 1; fi
hw sudo -n "$HOG" claim v80 4h "QShell A72 + slots test"; claimed=1
result CLAIM PASS

# ---------------------------------------------------------------- H1: program, link, A72 Linux
step H1-program
uart_pids=()
if [ $DRY = 0 ]; then
  for t in $(pj '" ".join(p["board"]["ttys"])'); do
    sudo -n stty -F "$t" 115200 raw -echo clocal -crtscts -hupcl
    sudo -n sh -c "exec cat $t > $RUN/uart-$(basename "$t")-program.log" & uart_pids+=($!)
  done
fi
program_and_rescan "$SHELL_PDI" shell
if [ $DRY = 0 ]; then
  sleep 5; for p in "${uart_pids[@]}"; do sudo -n kill "$p" 2>/dev/null || true; done
  for t in $(pj '" ".join(p["board"]["ttys"])'); do grep -q 'Versal>' "$RUN/uart-$(basename "$t")-program.log" && TTY=$t; done
  if [ -z "$TTY" ]; then
    for t in $(pj '" ".join(p["board"]["ttys"])'); do
      sudo -n "$PY" - "$t" >> "$RUN/uart-probe.log" 2>&1 <<'EOF' && TTY=$t && break
import os, sys, select, time
fd = os.open(sys.argv[1], os.O_RDWR | os.O_NOCTTY); os.write(fd, b"\r"); buf = b""; end = time.time() + 3
while time.time() < end:
    if select.select([fd], [], [], 0.2)[0]: buf += os.read(fd, 4096)
print(sys.argv[1], repr(buf[-200:])); sys.exit(0 if b"Versal>" in buf else 1)
EOF
    done
  fi
  test -n "$TTY" || { result FIRST_LIGHT "FAIL (no U-Boot prompt on any V80 UART)"; exit 1; }
else
  TTY=$(pj 'p["board"]["ttys"][0]')
fi
result FIRST_LIGHT "PASS console $TTY"
step H1-linux
test "$(binding $BDF)" = none
root "$BOOT" --bdf "$BDF" --tty "$TTY" --build "$BUNDLE" --log "$RUN/uart-linux.log" --mailbox 16 > "$RUN/boot.log" 2>&1 \
  || { tail -20 "$RUN/boot.log"; result LINUX FAIL; exit 1; }
health linux
result LINUX "PASS (shared-DDR mailbox 16/16, no slot access)"

MODE=$(pj 'p.get("mode", "full")')
if [ "$MODE" = early ]; then
  step E1-a72-selftest
  a72 selftest 60 'uname -a; grep -c ^processor /proc/cpuinfo; head -2 /proc/meminfo; cat /proc/uptime; dmesg | grep -ciE "error|fail"' \
    || { result A72_SELFTEST "FAIL (console)"; exit 1; }
  [ $DRY = 1 ] || grep -q 'Linux' "$RUN/a72-selftest.txt" || { result A72_SELFTEST FAIL; exit 1; }
  result A72_SELFTEST "PASS $(tr -d '\r' < "$RUN/a72-selftest.txt" 2>/dev/null | grep -m1 -o 'Linux [^ ]* [^ ]*')"
  step E1-a72-reads
  cmd=""; for a in $(pjl 'p["a72_reads"]["shell_regs"]'); do cmd="$cmd echo SHELL $a \$(devmem $a 64);"; done
  a72 shell-regs 60 "$cmd" || { result A72_SHELL_REGS "FAIL (console)"; exit 1; }
  health a72-shell-regs
  result A72_SHELL_REGS "PASS $(grep -c '^SHELL 0x' "$RUN/a72-shell-regs.txt" 2>/dev/null || true) registers"
  cmd=""; for a in $(pjl 'p["a72_reads"]["slot_tlbs"]'); do cmd="$cmd echo TLB $a \$(devmem $a 32);"; done
  a72 slot-tlbs 60 "$cmd" || { result A72_SLOT_WINDOWS "FAIL (console)"; exit 1; }
  health a72-slot-tlbs
  result A72_SLOT_WINDOWS "PASS $(grep -c '^TLB 0x' "$RUN/a72-slot-tlbs.txt" 2>/dev/null || true) of 6 TLB windows (slots 0-2)"

  step E2-driver
  gate "$SHELL_PKG" before-insert
  insert_driver || exit 1
  a72_alive after-driver
  root timeout 30 "$QSHELL" control-status > "$RUN/control-status.txt" || { result CONTROL_STATUS FAIL; exit 1; }
  health control-status; result CONTROL_STATUS PASS
  # QShell's control page: base from the shell's service_ctrl_base register (0x60),
  # read only when it lies inside the 32 KiB shell control window.
  a72 qshell-identity 60 'b=$(devmem 0x400000060 64); echo BASE $b; if [ $((b)) -gt 0 ] && [ $((b)) -lt 32768 ] && [ $((b & 4095)) -eq 0 ]; then for o in 0 8 16 48 56; do a=$(printf 0x%x $((0x400000000 + b + o))); echo QSHELL $o $(devmem $a 64); done; else echo QSHELL_BASE_OUT_OF_RANGE; fi' \
    || { result A72_QSHELL_IDENTITY "FAIL (console)"; exit 1; }
  health a72-qshell-identity
  if [ $DRY = 0 ] && ! grep -qi 'QSHELL 0 0x0*31435351' "$RUN/a72-qshell-identity.txt"; then
    result A72_QSHELL_IDENTITY "FAIL (magic not read; see a72-qshell-identity.txt)"; exit 1; fi
  result A72_QSHELL_IDENTITY "PASS magic 0x31435351"
  root "$HUGE" 1024
  step E2-host-d3-slot0
  mixed d3-slot0 e2-d3-slot0 --setup
  a72_alive after-e2

  step E3-slot0-reload-while-a72-polls
  poll=""; for a in $(pjl 'p["a72_reads"]["poll"]'); do poll="$poll a72_mmio_lat $a 15000000 &"; done
  a72 poll 600 "$poll wait; echo POLL_DONE" & poll_pid=$!; bg_pids+=($poll_pid)
  [ $DRY = 1 ] || sleep 1.5   # both pollers run ~10 s (15M timed + 15M back-to-back reads, 120 MB each of 976 MB)
  printf 'swap-start %s\n' "$(date -u +%FT%T.%NZ)" > "$RUN/e3-times.log"
  reconfigure 0 d3
  printf 'swap-end %s\n' "$(date -u +%FT%T.%NZ)" >> "$RUN/e3-times.log"
  kill -0 $poll_pid 2>/dev/null || [ $DRY = 1 ] || { result A72_POLL "FAIL: polling ended before the reload did (raise the poll count)"; exit 1; }
  wait $poll_pid || { result A72_POLL "FAIL (console)"; exit 1; }
  bg_pids=()
  health e3
  if [ $DRY = 0 ]; then
    [ "$(grep -c '^read_ns' "$RUN/a72-poll.txt")" = 2 ] && grep -q POLL_DONE "$RUN/a72-poll.txt" \
      || { result A72_POLL "FAIL (see a72-poll.txt)"; exit 1; }
  fi
  result A72_POLL "PASS slots 1+2 TLB windows during the slot-0 reload: $(grep -E '^read_ns' "$RUN/a72-poll.txt" 2>/dev/null | tr '\n' ' ')"
  mixed d3-slot0 e3-d3-slot0-after --setup
  a72_alive end

  step unload
  for b in /sys/bus/pci/drivers/$MOD/????:??:??.?; do test ! -e "$b" || test "${b##*/}" = "$BDF" || { result UNLOAD "REFUSED: $MOD serves ${b##*/}"; exit 1; }; done
  root timeout 60 rmmod "$MOD"; our_driver=0; health rmmod; result UNLOAD PASS
  step finished
  exit 0
fi

# ---------------------------------------------------------------- H2: driver, host-driven slots
step H2-driver
gate "$SHELL_PKG" before-insert
insert_driver || exit 1
a72_alive after-driver
root timeout 30 "$QSHELL" control-status > "$RUN/control-status.txt" || { result CONTROL_STATUS FAIL; exit 1; }
health control-status; result CONTROL_STATUS PASS
root "$HUGE" 1024
step H2-host-slots
mixed initial h2-initial-d3-d9-lb --setup
a72_alive after-h2

# ---------------------------------------------------------------- H3: MicroBlossom in slot 2, A72-driven
step H3-load-microblossom
reconfigure "$MB_SLOT" microblossom
root "$PY" "$HERE/vfpga_check_slot.py" "$BDF" "$MB_HOST_OFFSET" "$MB_INFO" > "$RUN/vfpga-check.txt" 2>&1 \
  || { cat "$RUN/vfpga-check.txt"; result MB_IDENTITY FAIL; exit 1; }
result MB_IDENTITY "PASS $(tail -1 "$RUN/vfpga-check.txt" 2>/dev/null)"
step H3-a72-decode
a72 decode 1200 "mb-run $A72_BASE $MB_REPEAT" || { result MB_DECODE "FAIL (console)"; exit 1; }
health a72-decode
mb_verify decode
a72 mmio-latency 300 "a72_mmio_lat $A72_BASE 20000" || true
result A72_MMIO_LATENCY "$(grep -E 'read_ns|p50' "$RUN/a72-mmio-latency.txt" 2>/dev/null | head -2 | tr '\n' ' ')"
mixed with-mb h3-d3-d9-with-mb --setup

# ---------------------------------------------------------------- H4: live swaps in slot 2
# The unaffected slots run ONE long byte-exact batch per swap that spans the
# reconfiguration. A batch numbers its rounds from 0 on routes that are not set
# up again, so each batch follows its own --setup-only (no round-ID replay: 0x14).
# Nothing reads slot 2's window while it is being reconfigured.
swap_slot2() { # $1 label, $2 target app
  local start end spanned
  root timeout 120 "$QSHELL" mixed-replay --manifest "$S/$(pj "p['manifests']['with-mb']")" --setup --setup-only --packed-return \
    || { result "SWAP_$1" "FAIL setup"; return 1; }
  ( printf 'batch-start %s\n' "$(date -u +%FT%T.%NZ)"
    mixed swap-during "during-$1" || exit 1
    printf 'batch-end %s\n' "$(date -u +%FT%T.%NZ)" ) > "$RUN/during-$1-traffic.log" 2>&1 &
  traffic_pid=$!; bg_pids+=($traffic_pid)
  [ $DRY = 1 ] || sleep 2   # the batch is running (about 17 s)
  kill -0 $traffic_pid 2>/dev/null || [ $DRY = 1 ] || { result "SWAP_$1" "FAIL: traffic ended before the swap started"; return 1; }
  start=$(date -u +%FT%T.%NZ)
  reconfigure 2 "$2" || return 1
  end=$(date -u +%FT%T.%NZ)
  printf '%s reconfigure-start %s\n%s reconfigure-end %s\n' "$1" "$start" "$1" "$end" >> "$RUN/swap-window.txt"
  spanned=1; kill -0 $traffic_pid 2>/dev/null || spanned=0
  wait $traffic_pid || { traffic_pid=""; result "SWAP_$1" "FAIL: the slot 0+1 batch failed"; return 1; }
  traffic_pid=""; bg_pids=()
  if [ $DRY = 0 ] && [ $spanned = 0 ]; then
    result "SWAP_$1" "FAIL: the byte-exact batch ended before the reconfiguration finished (no overlap evidence)"; return 1; fi
  result "SWAP_$1" "PASS slot 2 -> $2; one byte-exact batch on slots 0+1 running from before $start until after $end"
}
step H4-swap-slot2-to-loopback
swap_slot2 mb-to-lb loopback || exit 1
mixed initial h4-after-d3-d9-lb --setup || exit 1
a72_alive after-h4a
step H4-swap-slot2-to-microblossom
swap_slot2 lb-to-mb microblossom || exit 1
root "$PY" "$HERE/vfpga_check_slot.py" "$BDF" "$MB_HOST_OFFSET" "$MB_INFO" > "$RUN/vfpga-check-h4.txt" 2>&1 \
  || { cat "$RUN/vfpga-check-h4.txt"; result MB_IDENTITY_after_swap FAIL; exit 1; }
result MB_IDENTITY_after_swap "PASS $(tail -1 "$RUN/vfpga-check-h4.txt" 2>/dev/null)"
a72 decode-after-swap 1200 "mb-run $A72_BASE $MB_REPEAT" || { result MB_DECODE_after_swap "FAIL (console)"; exit 1; }
health a72-decode-after-swap
mb_verify decode-after-swap || exit 1
mixed with-mb h4-after-d3-d9-with-mb --setup || exit 1
a72_alive end
result SWAP PASS

step unload
for b in /sys/bus/pci/drivers/$MOD/????:??:??.?; do test ! -e "$b" || test "${b##*/}" = "$BDF" || { result UNLOAD "REFUSED: $MOD serves ${b##*/}"; exit 1; }; done
root timeout 60 rmmod "$MOD"; our_driver=0; health rmmod; result UNLOAD PASS
step finished
# The EXIT trap restores 652nng, checks bindings and releases the claim.
