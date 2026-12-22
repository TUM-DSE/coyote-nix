#!/usr/bin/env bash
# Multi-slot QShell + Helios hardware session for a V80 (81:00.0 behind 80:01.1) on the
# host named in plan.json (amy or rose; prepare.py --board).
# No BAR is read without a driver: after a rescan memory decode is off, and only the
# plain Coyote driver (which enables it) touches MMIO. Only config space and sysfs
# resource assignments are inspected before insert.
#
#   session.sh [--dry-run] <session-dir>      (session-dir holds plan.json from prepare.py)
#
# Order: preflight -> fpgahog claim -> static-clock timing gate -> program shell ->
# rescan 80:01.1 only -> link/BAR check -> gate again -> insert our coyote_driver ->
# placement matrix (byte-exact, all three slots each step) -> live RP1 swap with
# traffic on the other slots -> d9 latency -> optional d13 -> unload our driver ->
# optional dd7/pm01 baseline -> restore 652nng -> check bindings -> release.
# Stops at the first failure or host trouble (AER, lockups, hung tasks, command
# timeouts); the EXIT trap unloads our driver, restores 652nng when that is safe and
# always releases the claim. The U280 at e1:00.0 belongs to another user: its
# binding is recorded and re-checked, never changed.
#
# --dry-run (any host, no board): checks every artifact, hash, tool and fixture,
# runs the timing gate, validates fixtures with the result checker, and prints the
# hardware commands instead of running them.
set -euo pipefail
DRY=0
if [ "${1:-}" = --dry-run ]; then DRY=1; shift; fi
S=$(realpath "${1:?usage: session.sh [--dry-run] <session-dir>}")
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
export PATH="$(pj 'p["tools"]["utils"]'):$PATH"
BDF=$(pj 'p["board"]["bdf"]'); PORT=$(pj 'p["board"]["root_port"]')
QSHELL=$(pj 'p["tools"]["qshell"]'); BASE_QSHELL=$(pj 'p["tools"]["baseline_qshell"]')
PROGRAM_CLI=$(pj 'p["tools"]["program_cli"]'); HOG=$(pj 'p["tools"]["fpgahog"]')
RECONF=$(pj 'p["tools"]["reconfigure_app"]'); HUGE=$(pj 'p["tools"]["set_hugepages"]')
KO=$(pj 'p["driver"]["ko"]'); MOD=$(pj 'p["driver"]["name"]')
SHELL_PDI=$(pj 'p["shell"]["pdi"]'); SHELL_PKG=$(pj 'p["shell"]["package"]')
RESTORE_PDI=$(pj 'p["restore"]["pdi"]')
export FDEV_NAME=$(pj 'p["board"]["fdev_name"]') FPGA_BDF=$BDF FPGA_JTAG_TARGET=$(pj 'p["board"]["jtag_target"]')
export FPGA_PART_HINT=$(pj 'p["board"]["part_hint"]')
export COYOTE_NIX_IN_XILINX_DEVSHELL=1 COYOTE_NIX_XILINX_VERSION=2025.1 COYOTE_NIX_XILINX_VERSION_ACTIVE=2025.1
export COYOTE_NIX_HW_SERVER_PORT=3122 XILINX_LOCAL_USER_DATA=no COYOTE_NIX_BUILD_ROOT=$RUN/.build
export COYOTE_DEVICE_PREFIX=coyote_fpga
cd "$RUN"

step() { printf '\n=== %s %s\n' "$(date -u +%FT%TZ)" "$*"; }
checked() { printf '%s %s\n' "$1" "${*:2}" | tee -a "$RUN/RESULTS.txt"; }  # always really executed
result() { local tag=""; if [ $DRY = 1 ]; then tag=" [dry-run: not executed]"; fi; printf '%s %s%s\n' "$1" "${*:2}" "$tag" | tee -a "$RUN/RESULTS.txt"; }
# Hardware-affecting or root commands go through hw (printed only in dry-run).
hw() { if [ $DRY = 1 ]; then printf 'DRY:'; printf ' %q' "$@"; printf '\n'; else "$@"; fi; }
root() { hw sudo -n env COYOTE_DEVICE_PREFIX="$COYOTE_DEVICE_PREFIX" "$@"; }
binding() { local l=/sys/bus/pci/devices/$1/driver; test -L "$l" && basename "$(readlink -f "$l")" || echo none; }
kids() { ls -d /sys/devices/pci0000:80/$PORT/0000:??:??.? 2>/dev/null | xargs -rn1 basename || true; }

DMESG_MARK=0
health() { # host trouble since the last mark stops the session
  [ $DRY = 1 ] && return 0
  local now=$RUN/dmesg-now-$BASHPID.txt
  sudo -n dmesg > "$now"
  tail -n +"$((DMESG_MARK + 1))" "$now" > "$RUN/dmesg-$1.txt"
  DMESG_MARK=$(wc -l < "$now")
  if grep -Ei 'AER|soft lockup|hard LOCKUP|hung_task|blocked for more than|Uncorrect|pcieport.*error|Surprise|DMAR|IOMMU fault|BUG:|Oops' "$RUN/dmesg-$1.txt"; then
    result HOST_TROUBLE "after $1"; return 1; fi
}

E1_DRV=""; E1_MOD=""
foreign_unchanged() {
  local f
  for f in $(pjl 'p["board"]["foreign_bdfs"]'); do
    test "$(binding "$f")" = "$E1_DRV" || { echo "ERROR: $f binding changed"; return 1; }
  done
}
foreign_users() { # processes holding our endpoint or Coyote device nodes
  [ $DRY = 1 ] && return 0
  if sudo -n lsof /sys/bus/pci/devices/$BDF/resource* /dev/${COYOTE_DEVICE_PREFIX}* 2>/dev/null | grep -v '^COMMAND'; then
    echo "ERROR: endpoint or Coyote device nodes in use by another process"; return 1; fi
}

claimed=0; our_driver=0; traffic_pid=""; programmed=0
cleanup() {
  local rc=$? ok
  trap - EXIT; set +e
  step "cleanup rc=$rc"
  if [ -n "$traffic_pid" ]; then touch "$RUN/stop-traffic"; timeout 200 tail --pid="$traffic_pid" -f /dev/null; fi
  restore_ok=1
  if [ "$our_driver" = 1 ] && [ -d /sys/module/$MOD ]; then
    ok=1
    for b in /sys/bus/pci/drivers/$MOD/????:??:??.?; do test ! -e "$b" || test "${b##*/}" = "$BDF" || ok=0; done
    if [ $ok = 1 ] && root timeout 60 rmmod "$MOD"; then result UNLOAD "PASS (cleanup)"; our_driver=0
    else result UNLOAD "FAIL (cleanup): driver left loaded; NOT reprogramming"; restore_ok=0; rc=1; fi
  fi
  if [ "$claimed" = 1 ] && [ "$programmed" = 1 ] && [ $restore_ok = 1 ]; then
    if [ "$(binding $BDF)" = none ] && foreign_unchanged && health pre-restore; then
      restore_shell || rc=2
    else result RESTORE "SKIPPED: bindings changed or host trouble; manual recovery needed"; rc=2; fi
  fi
  if [ $DRY = 0 ] && [ "$claimed" = 1 ]; then sudo -n dmesg > "$RUN/dmesg-after.txt" 2>&1; fi
  printf 'bindings-after: %s=%s e1=%s\n' "$BDF" "$(binding $BDF)" "$(binding 0000:e1:00.0)" | tee -a "$RUN/RESULTS.txt"
  if [ "$claimed" = 1 ]; then
    if hw sudo -n "$HOG" release v80; then result CLAIM released; else result CLAIM "RELEASE FAILED: release manually"; rc=1; fi
  fi
  if [ $DRY = 0 ] && [ "$claimed" = 1 ]; then sudo -n "$HOG" status 2>&1 | tee "$RUN/fpgahog-after.txt"; fi
  result SESSION "exit $rc"
  exit "$rc"
}
trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM HUP

program_and_rescan() { # $1 pdi, $2 label
  local pdi=$1 t0 ok
  # Explicit returns: this also runs from the EXIT trap, where errexit is off.
  test "$(binding $BDF)" = none || { result "PROGRAM_$2" "REFUSED: $BDF bound"; return 1; }
  foreign_unchanged || return 1
  programmed=1
  hw "$PROGRAM_CLI" "$pdi" > "$RUN/program-$2.log" 2>&1 || { tail -20 "$RUN/program-$2.log"; result "PROGRAM_$2" FAIL; return 1; }
  health "program-$2"
  [ $DRY = 1 ] || sleep 15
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
  cat /sys/bus/pci/devices/$BDF/resource > "$RUN/resources-$2.txt" 2>/dev/null || true
  health "rescan-$2"; foreign_unchanged
  # Another user's driver may claim the endpoint on rescan: never unbind it.
  # Stop here; cleanup then skips the restore (binding not none) and releases.
  if [ "$(binding $BDF)" != none ]; then
    result "LINK_$2" "STOP: $BDF bound by $(binding $BDF) after rescan (foreign driver; not unbinding)"; return 1; fi
  test $ok = 1 && test "$(kids)" = "$BDF" || { result "LINK_$2" "FAIL (endpoint absent)"; return 1; }
  grep -q 'DLActive+' "$RUN/port-$2.txt" || { result "LINK_$2" "FAIL (DLActive-)"; return 1; }
  grep -E 'LnkSta:' "$RUN/port-$2.txt" | head -1
  local res b s e f; mapfile -t res < /sys/bus/pci/devices/$BDF/resource
  for b in 0 2 4; do read -r s e f <<< "${res[$b]}"; [ "$((s))" -gt 0 ] && [ "$((e))" -gt "$((s))" ] || { result "LINK_$2" "FAIL (BAR$b unassigned)"; return 1; }; done
  result "LINK_$2" "PASS $(grep -oE 'LnkSta:[^,]*, Width x[0-9]+' "$RUN/port-$2.txt" | head -1)"
}

restore_shell() {
  step restore-652nng
  if program_and_rescan "$RESTORE_PDI" restore; then result RESTORE PASS; else result RESTORE "FAIL: 81:00.0 not back; manual recovery"; return 1; fi
  test "$(binding $BDF)" = none && foreign_unchanged
}


gate() { # $1 package, $2 label: static-clock safety gate before any driver insert
  if "$PY" -I "$HERE/timing_gate.py" "$1" --json "$RUN/gate-$2.json" > /dev/null; then
    checked "GATE_$2" "PASS 333MHz WNS $(pj_file "$RUN/gate-$2.json" 'p["static"]["wns"]')"
  else
    checked "GATE_$2" "REJECT $(pj_file "$RUN/gate-$2.json" 'p.get("reasons", p.get("error"))')"; return 1
  fi
  local w; w=$(pj_file "$RUN/gate-$2.json" 'p["warnings"]')
  [ "$w" = "[]" ] || checked "TIMING_WARNING_$2" "$w"
}
pj_file() { "$PY" -c 'import json,sys; p=json.load(open(sys.argv[1])); v=eval(sys.argv[2]); print(v if isinstance(v,str) else json.dumps(v))' "$1" "$2"; }

insert_driver() { # $1 label
  test "$(binding $BDF)" = none || { result "DRIVER_$1" "REFUSED: $BDF bound"; return 1; }
  foreign_unchanged || return 1
  foreign_users || return 1
  if [ -d /sys/module/$MOD ]; then result "DRIVER_$1" "REFUSED: module $MOD already loaded (another user?)"; return 1; fi
  test "$(modinfo -F vermagic "$KO" | cut -d' ' -f1)" = "$(uname -r)" || [ $DRY = 1 ] || { result "DRIVER_$1" "REFUSED: vermagic != $(uname -r)"; return 1; }
  our_driver=1
  root timeout 60 insmod "$KO" || { result "DRIVER_$1" "FAIL insmod"; health "insmod-$1"; return 1; }
  if [ $DRY = 0 ]; then
    local i; for i in $(seq 50); do [ "$(binding $BDF)" = "$MOD" ] && break; sleep 0.2; done
    [ "$(binding $BDF)" = "$MOD" ] || { result "DRIVER_$1" "FAIL: not bound"; return 1; }
  fi
  health "insmod-$1"; foreign_unchanged
  result "DRIVER_$1" PASS
}
unload_driver() { # $1 label
  local b
  for b in /sys/bus/pci/drivers/$MOD/????:??:??.?; do test ! -e "$b" || test "${b##*/}" = "$BDF" || { result "UNLOAD_$1" "REFUSED: $MOD serves ${b##*/}"; return 1; }; done
  root timeout 60 rmmod "$MOD"; our_driver=0
  health "rmmod-$1"; result "UNLOAD_$1" PASS
}

reconfigure() { # $1 region, $2 app
  local pdi sum
  pdi=$(pj "[c for c in p['catalogue'] if c['region']==$1 and c['app']=='$2'][0]['pdi']")
  sum=$(pj "[c for c in p['catalogue'] if c['region']==$1 and c['app']=='$2'][0]['sha256']")
  echo "$sum  $pdi" | sha256sum -c --quiet - || { result RECONFIGURE "REFUSED: hash mismatch $pdi"; return 1; }
  root timeout 120 "$RECONF" --device 0 --vfpga "$1" "$pdi" || { result RECONFIGURE "FAIL region $1 $2"; return 1; }
  health "reconfigure-$1-$2"
  CURRENT[$1]=$2
}

mixed() { # $1 manifest (relative to $S), $2 output label, extra args...
  local m=$S/$1 o=$RUN/$2.jsonl
  root timeout 120 "$QSHELL" mixed-replay --manifest "$m" --packed-return --output "$o" "${@:3}" \
    || { result "$2" "FAIL (qshell exit; data mismatch or timeout)"; health "$2"; return 1; }
  health "$2"
  [ $DRY = 1 ] && return 0
  "$PY" -I "$HERE/check_results.py" mixed "$o" "$m" | tee "$RUN/$2.check.json"
  "$PY" -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["byte_exact"] else 1)' "$RUN/$2.check.json" \
    || { result "$2" "FAIL byte-exact (possibly timing-related: 250 MHz violations allowed by the gate)"; return 1; }
  result "$2" "PASS byte-exact $(pj_file "$RUN/$2.check.json" 'p["records"]') records"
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
          (plan["baseline"]["pdi"], plan["baseline"]["pdi_sha256"]), (plan["baseline"]["app_pdi"], plan["baseline"]["app_pdi_sha256"]),
          (plan["driver"]["ko"], plan["driver"]["sha256"]), (plan["latency"]["payloads"], plan["latency"]["payloads_sha256"])]
checks += [(c["pdi"], c["sha256"]) for c in plan["catalogue"]]
checks += [(s / f, h) for f, h in plan["files"].items()]
checks += list(plan["latency"]["rtl_sha256"].items())
checks += [(here / n, h) for n, h in plan["scripts"].items()]
bad = [str(p) for p, h in checks if sha(p) != h]
dry = sys.argv[-1] == "1"
for k, t in plan["tools"].items():
    if dry and k in plan.get("host_only_tools", []):
        continue  # exists only on the target host; checked there
    assert Path(t).exists(), t
print(f"verified {len(checks)} artifact hashes; mismatches: {bad}")
sys.exit(1 if bad else 0)
EOF
checked PREFLIGHT_HASHES PASS
# Fixtures must pass the result checker against themselves (format/round sanity).
for m in $(pjl '[s["manifest"] for s in p["placement_steps"]] + ([p["swap"]["setup_manifest"], p["swap"]["after_manifest"]] if p["swap"] else [])'); do
  "$PY" - "$S/$m" "$RUN/selftest.jsonl" <<'EOF'
import sys, json
from pathlib import Path
m = Path(sys.argv[1]); rows = [l.split("\t") for l in m.read_text().splitlines() if l]
exp = {int(r[0]): (m.parent / r[9]).read_text().split() for r in rows}
n = len(next(iter(exp.values())))
with open(sys.argv[2], "w") as f:
    f.write(json.dumps({"kind": "setup"}) + "\n")
    for i in range(n):
        f.write(json.dumps({"round": i, "responses": [{"endpoint": e, "payload": v[i]} for e, v in exp.items()]}) + "\n")
EOF
  "$PY" -I "$HERE/check_results.py" mixed "$RUN/selftest.jsonl" "$S/$m" > /dev/null
done
checked PREFLIGHT_FIXTURES PASS
if [ $DRY = 0 ]; then
  HOST=$(pj 'p["board"]["host"]')
  test "$(hostname -s)" = "$HOST" || { echo "not on $HOST"; exit 1; }
  # The host may have rebooted into another kernel since the plan was made.
  KVER=$(modinfo -F vermagic "$KO" | cut -d' ' -f1)
  [ "$KVER" = "$(uname -r)" ] || { result PREFLIGHT "REFUSED: driver built for $KVER, running $(uname -r)"; exit 1; }
  # The V80's own UART ports (rose): must belong to this board's serial and be idle.
  for t in $(pj '" ".join(p["board"]["ttys"])'); do
    udevadm info -q property "$t" | grep -q "ID_SERIAL=.*$FPGA_JTAG_TARGET" || { result PREFLIGHT "REFUSED: $t is not the V80 ($FPGA_JTAG_TARGET)"; exit 1; }
    if sudo -n lsof "$t" 2>/dev/null | grep -v '^COMMAND'; then result PREFLIGHT "REFUSED: $t in use"; exit 1; fi
  done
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
  sudo -n lspci -vv -s "$PORT" > "$RUN/port-before.txt"
  sudo -n "$HOG" status 2>&1 | tee "$RUN/fpgahog-before.txt"
else
  E1_DRV=$(binding 0000:e1:00.0)
fi
result PREFLIGHT PASS

# ---------------------------------------------------------------- gate, claim, program
step timing-gate
GATE_OK=1; gate "$SHELL_PKG" shell || GATE_OK=0
if [ $GATE_OK = 0 ] && [ $DRY = 0 ]; then echo "static clock not clean: refusing before claim"; exit 1; fi
hw sudo -n "$HOG" claim v80 4h "QShell multi-slot Helios test"; claimed=1
result CLAIM PASS

step program-shell
program_and_rescan "$SHELL_PDI" shell
step driver
gate "$SHELL_PKG" shell-before-insert || { [ $DRY = 1 ] && echo "DRY: real session stops here (gate rejected); continuing to print commands"; [ $DRY = 1 ]; }
insert_driver multislot
root timeout 30 "$QSHELL" control-status > "$RUN/control-status.txt" || { result CONTROL_STATUS FAIL; exit 1; }
health control-status; result CONTROL_STATUS PASS
root "$HUGE" 1024

# ---------------------------------------------------------------- placement matrix
declare -a CURRENT=(none none none)
step placement-matrix
nsteps=$(pj 'len(p["placement_steps"])')
for i in $(seq 0 $((nsteps - 1))); do
  name=$(pj "p['placement_steps'][$i]['name']")
  step "$name"
  for r in 0 1 2; do
    app=$(pj "p['placement_steps'][$i]['config'][$r]")
    [ "${CURRENT[$r]}" = "$app" ] || reconfigure "$r" "$app"
  done
  mixed "$(pj "p['placement_steps'][$i]['manifest']")" "$name" --setup
done
result PLACEMENT "PASS $(pj 'sorted({(c["app"], c["region"]) for c in p["catalogue"] if c["app"] != "d13"})')"

# A reduced plan (prepare.py --only-config) has no swap: it ends after the
# concurrent configuration, without swap, latency, d13 or baseline.
REDUCED=$(pj 'p["swap"] is None')
if [ "$REDUCED" = true ]; then
  result REDUCED "concurrent configuration only: no swap, latency, d13 or baseline"
  step unload-multislot
  unload_driver multislot
  step finished
  exit 0
fi

# ---------------------------------------------------------------- live RP1 swap
step live-swap
for r in 0 1 2; do app=$(pj "p['swap']['base'][$r]"); [ "${CURRENT[$r]}" = "$app" ] || reconfigure "$r" "$app"; done
mixed "$(pj 'p["swap"]["setup_manifest"]')" swap-before --setup
root timeout 120 "$QSHELL" mixed-replay --manifest "$S/$(pj 'p["swap"]["setup_manifest"]')" --setup --setup-only --packed-return
# Unaffected slots run ONE long byte-exact batch that spans the reconfiguration.
# A batch numbers its rounds from 0 on routes that are not re-set up during the
# swap, so a second batch would replay round IDs (QShell rejects it: 0x14).
swap_traffic() {
  printf 'batch-start %s\n' "$(date -u +%FT%T.%NZ)"
  mixed "$(pj 'p["swap"]["during_manifest"]')" during || return 1
  printf 'batch-end %s\n' "$(date -u +%FT%T.%NZ)"
}
swap_traffic > "$RUN/during-traffic.log" 2>&1 &
traffic_pid=$!
[ $DRY = 1 ] || sleep 2   # the batch is running (it lasts about 17 s)
kill -0 $traffic_pid 2>/dev/null || [ $DRY = 1 ] || { result SWAP "FAIL: traffic ended before the swap started"; exit 1; }
swap_start=$(date -u +%FT%T.%NZ)
step "swap-rp1-$(pj 'p["swap"]["target_app"]')-start"
reconfigure 1 "$(pj 'p["swap"]["target_app"]')"
swap_end=$(date -u +%FT%T.%NZ)
step swap-end
printf 'reconfigure-start %s\nreconfigure-end %s\n' "$swap_start" "$swap_end" >> "$RUN/swap-window.txt"
spanned=1; kill -0 $traffic_pid 2>/dev/null || spanned=0
wait $traffic_pid || { traffic_pid=""; result SWAP "FAIL: traffic batch failed"; exit 1; }; traffic_pid=""
if [ $DRY = 0 ] && [ $spanned = 0 ]; then
  result SWAP_TRAFFIC "FAIL: the byte-exact batch ended before the reconfiguration finished (no overlap evidence)"; exit 1
fi
result SWAP_TRAFFIC "PASS one byte-exact batch on regions 0+2 running from before $swap_start until after $swap_end (during-traffic.log, swap-window.txt)"
mixed "$(pj 'p["swap"]["after_manifest"]')" swap-after --setup
result SWAP PASS

# ---------------------------------------------------------------- latency (d9 in region 1)
step d9-latency-multislot
root timeout 120 "$QSHELL" mixed-replay --manifest "$S/$(pj 'p["swap"]["after_manifest"]')" --setup --setup-only --packed-return
mapfile -t LAT_ARGS < <(pjl 'p["latency"]["multislot_replay"]')
SHOTS=$(pj 'p["latency"]["shots"]')
root timeout 900 "$QSHELL" replay --payloads "$(pj 'p["latency"]["payloads"]')" --output "$RUN/d9-latency-multislot.jsonl" --limit "$SHOTS" "${LAT_ARGS[@]}" \
  || { result LATENCY_MULTISLOT FAIL; health latency; exit 1; }
health latency
if [ $DRY = 0 ]; then
  mapfile -t SHARDS < <(pjl 'p["latency"]["rtl_shards"]')
  "$PY" -I "$HERE/check_results.py" latency "$RUN/d9-latency-multislot.jsonl" "$(pj 'p["latency"]["summarize"]')" "${SHARDS[@]}" | tee "$RUN/d9-latency-multislot.check.json"
  "$PY" -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["byte_exact"] else 1)' "$RUN/d9-latency-multislot.check.json" \
    || { result LATENCY_MULTISLOT "FAIL byte-exact vs RTL (possibly timing-related)"; exit 1; }
  result LATENCY_MULTISLOT "PASS $(cat "$RUN/d9-latency-multislot.check.json")"
fi

# ---------------------------------------------------------------- optional d13 (reported separately)
if [ "$(pj 'p["d13"] is not None')" = true ]; then
  step d13-optional
  for r in 0 1 2; do app=$(pj "p['d13']['config'][$r]"); [ "${CURRENT[$r]}" = "$app" ] || reconfigure "$r" "$app" || { result D13 "FAIL reconfigure (optional)"; break; }; done
  mixed "$(pj 'p["d13"]["manifest"]')" d13-optional --setup || result D13 "FAIL (optional, reported separately)"
fi

step unload-multislot
unload_driver multislot

# ---------------------------------------------------------------- baseline: dd7 shell + pm01 d9
if [ "${SKIP_BASELINE:-0}" != 1 ]; then
  step baseline-dd7-pm01
  gate "$(pj 'p["baseline"]["shell"]')" baseline
  program_and_rescan "$(pj 'p["baseline"]["pdi"]')" baseline
  insert_driver baseline
  root timeout 120 "$RECONF" --device 0 --vfpga 0 "$(pj 'p["baseline"]["app_pdi"]')"; health baseline-reconfigure
  mapfile -t BASE_ARGS < <(pjl 'p["latency"]["baseline_replay"]')
  root timeout 900 "$BASE_QSHELL" replay --payloads "$(pj 'p["latency"]["payloads"]')" --output "$RUN/d9-latency-baseline.jsonl" --limit "$SHOTS" "${BASE_ARGS[@]}" \
    || { result LATENCY_BASELINE FAIL; health baseline; exit 1; }
  health baseline
  if [ $DRY = 0 ]; then
    "$PY" -I "$HERE/check_results.py" latency "$RUN/d9-latency-baseline.jsonl" "$(pj 'p["latency"]["summarize"]')" "${SHARDS[@]}" | tee "$RUN/d9-latency-baseline.check.json"
    result LATENCY_BASELINE "$(cat "$RUN/d9-latency-baseline.check.json")"
  fi
  unload_driver baseline
fi
checked ARCHIVED_BASELINE "$("$PY" -c 'import json,sys; d=json.load(open(sys.argv[1])); print({k: d[k] for k in ("service_round_trip_ns_per_record","host_round_trip_ns")})' "$(pj 'p["latency"]["archived_baseline_summary"]')")"
step finished
# The EXIT trap restores 652nng, checks bindings and releases the claim.
