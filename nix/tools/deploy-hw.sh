program_cmd="program-cli"
image_arg=""
driver_arg=""
no_driver=0
verbosity=0
step_timeout_s=120
program_timeout_s=3600
# deploy-hw claims the FPGA with fpgahog unless --no-claim. A claim the caller
# already holds (for example from `claim`) is reused and left alone. A claim
# deploy-hw creates is kept on success and released on failure, or also on
# success with --release. Ownership is the fpgahog token: a token release
# cannot release a reused claim.
hog_enabled=1
hog_expiry=never
release_on_success=0
hog_token=""
hog_receipt=""
# acquiring, created or reused.
hog_state=""
hog_command=()
root_port=""
root_port_power=""
root_port_power_orig=""
root_port_power_pending=0

# Programming and rediscovery need the FPGA's root port runtime-active: a
# suspended port returns ffff for the endpoint's config space, so the endpoint
# can vanish or come back without its BARs. fpga-nix's hot-reset holds the port
# only during its own reset and rescan; deploy-hw holds it (power/control=on)
# from the pre-program hot reset until the driver is inserted (with --no-driver:
# until the hugepages are set), then restores
# the previous value, also on failure or a signal. The port is the board's
# root port (checked to be the endpoint's parent) or else the endpoint's parent.
resolve_root_port_power() {
  if [ -n "${FPGA_ROOT_PORT:-}" ]; then
    root_port="$(coyote_normalize_bdf "$FPGA_ROOT_PORT")" || return 1
  else
    root_port="$(basename "$(dirname "$(readlink -f "/sys/bus/pci/devices/$FPGA_BDF")")")"
  fi
  root_port_power="/sys/bus/pci/devices/$root_port/power/control"
}

hold_root_port_power() {
  local current
  resolve_root_port_power || return 1
  if [ ! -e "$root_port_power" ]; then
    echo "Note: $root_port has no runtime PM control; not holding it runtime-active." >&2
    return 0
  fi
  current="$(<"$root_port_power")"
  root_port_power_orig="$current"
  [ "$current" != on ] || return 0
  echo "Holding root port $root_port runtime-active (power/control $current -> on)." >&2
  root_port_power_pending=1
  echo on | sudo tee "$root_port_power" >/dev/null || return 1
  if [ "$(<"$root_port_power")" != on ]; then
    echo "ERROR: cannot set power/control=on for $root_port." >&2
    return 1
  fi
}

# A root-port rescan re-adds the port; fpga-nix then holds it on again, so the
# expected value here is on. Anything else is someone else's change: keep it.
restore_root_port_power() {
  local current
  [ "$root_port_power_pending" -eq 1 ] || return 0
  if [ ! -e "$root_port_power" ]; then
    echo "ERROR: $root_port is gone; cannot restore power/control=$root_port_power_orig." >&2
    return 1
  fi
  current="$(<"$root_port_power")"
  if [ "$current" = on ]; then
    echo "$root_port_power_orig" | sudo tee "$root_port_power" >/dev/null || return 1
    current="$(<"$root_port_power")"
  fi
  if [ "$current" != "$root_port_power_orig" ]; then
    echo "ERROR: power/control of $root_port is $current, not $root_port_power_orig;" \
      "not overwriting a concurrent change." >&2
    return 1
  fi
  root_port_power_pending=0
  echo "Restored power/control=$root_port_power_orig on root port $root_port." >&2
}

# Armed before acquisition: even a failed acquire may have persisted its claim.
# A token release cannot release a reused claim.
cleanup_deploy() {
  local rc=$?
  trap - EXIT INT TERM HUP
  if ! restore_root_port_power; then
    echo "ERROR: power/control of root port $root_port not restored. Restore it with:" >&2
    printf '  echo %q | sudo tee %q\n' "$root_port_power_orig" "$root_port_power" >&2
    [ "$rc" -ne 0 ] || rc=1
  fi
  if [ "$rc" -ne 0 ] && [ -n "$hog_token" ] && [ "$hog_state" != reused ]; then
    echo "Deployment failed; releasing the FPGA claim it created." >&2
    coyote_release_claim "$hog_token" || true
  fi
  exit "$rc"
}

log_v() {
  if [ "$verbosity" -ge 1 ]; then
    echo "$@"
  fi
  return 0
}

log_vv() {
  if [ "$verbosity" -ge 2 ]; then
    echo "$@"
  fi
  return 0
}

run_with_timeout() {
  local timeout_secs="$1"
  shift

  if [ "$timeout_secs" -gt 0 ]; then
    timeout "${timeout_secs}s" "$@"
  else
    "$@"
  fi
}

run_step() {
  local label="$1"
  local timeout_secs="$2"
  shift 2

  echo "$label"

  if [ "$verbosity" -eq 0 ]; then
    local out rc
    set +e
    out="$(run_with_timeout "$timeout_secs" "$@" 2>&1)"
    rc=$?
    set -e
    if [ "$rc" -ne 0 ]; then
      if [ "$rc" -eq 124 ]; then
        echo "ERROR: step timed out after ${timeout_secs}s: $label" >&2
      else
        echo "ERROR: step failed: $label" >&2
      fi
      [ -n "$out" ] && printf '%s\n' "$out" >&2
      echo "Hint: rerun with -v or -vv for more output." >&2
      exit "$rc"
    fi
    return 0
  fi

  local rc
  if [ "$verbosity" -ge 2 ]; then
    set -x
  fi

  set +e
  run_with_timeout "$timeout_secs" "$@"
  rc=$?
  set -e

  if [ "$verbosity" -ge 2 ]; then
    set +x
  fi

  if [ "$rc" -ne 0 ]; then
    if [ "$rc" -eq 124 ]; then
      echo "ERROR: step timed out after ${timeout_secs}s: $label" >&2
    else
      echo "ERROR: step failed: $label (exit $rc)" >&2
    fi
    exit "$rc"
  fi
}

usage() {
  echo "Usage: deploy-hw [options] image.bit|image.pdi" >&2
  echo "  Claims the FPGA with fpgahog first: reuses a claim you hold and leaves it alone; otherwise" >&2
  echo "  claims it, keeps the claim on success and releases it on failure." >&2
  echo "  --release         also release the claim deploy-hw created on success" >&2
  echo "  --claim-expiry <e> expiry of a new claim: never (default), 4h, or a date (--hog[=<e>] is the same)" >&2
  echo "  --no-claim        do not claim the FPGA" >&2
  echo "  --driver <ko>     Coyote driver module to load (COYOTE_DRIVER_KO); default: the site's driver package for this host" >&2
  echo "  --no-driver       stop after programming, rediscovery and hugepages, before insmod; load the driver" >&2
  echo "                    later with insert-driver" >&2
  echo "  -v|--verbose, -vv|--very-verbose, --timeout <sec>, --program-timeout <sec>, --program-cmd '<cmd ...>'" >&2
  coyote_hw_options_help
}

while [ $# -gt 0 ]; do
  if coyote_hw_option "$@"; then
    shift "${coyote_hw_shift:?}"
    continue
  fi
  case "$1" in
    --hog)
      hog_enabled=1
      hog_expiry=never
      shift
      ;;
    --hog=* | --claim-expiry=*)
      hog_enabled=1
      hog_expiry="${1#*=}"
      if [ -z "$hog_expiry" ]; then
        echo "ERROR: ${1%%=*} requires an expiry (for example ${1%%=*}=4h)." >&2
        exit 1
      fi
      shift
      ;;
    --claim-expiry)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        echo "ERROR: --claim-expiry requires an expiry (for example 4h)." >&2
        exit 1
      fi
      hog_enabled=1
      hog_expiry="$2"
      shift 2
      ;;
    --no-claim)
      hog_enabled=0
      shift
      ;;
    --release)
      release_on_success=1
      shift
      ;;
    --driver)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        echo "ERROR: --driver requires a .ko path" >&2
        exit 1
      fi
      driver_arg="$2"
      shift 2
      ;;
    --driver=*)
      driver_arg="${1#--driver=}"
      if [ -z "$driver_arg" ]; then
        echo "ERROR: --driver requires a .ko path" >&2
        exit 1
      fi
      shift
      ;;
    --no-driver)
      no_driver=1
      shift
      ;;
    --program-cmd)
      if [ $# -lt 2 ]; then
        echo "ERROR: --program-cmd requires a value" >&2
        exit 1
      fi
      program_cmd="$2"
      shift 2
      ;;
    -v|--verbose)
      verbosity=1
      shift
      ;;
    -vv|--very-verbose)
      verbosity=2
      shift
      ;;
    --timeout)
      if [ $# -lt 2 ]; then
        echo "ERROR: --timeout requires a value (seconds)" >&2
        exit 1
      fi
      step_timeout_s="$2"
      shift 2
      ;;
    --program-timeout)
      if [ $# -lt 2 ]; then
        echo "ERROR: --program-timeout requires a value (seconds)" >&2
        exit 1
      fi
      program_timeout_s="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --*)
      echo "ERROR: unknown option: $1" >&2
      exit 1
      ;;
    *)
      if [ -n "$image_arg" ]; then
        echo "ERROR: too many positional arguments" >&2
        usage
        exit 1
      fi
      image_arg="$1"
      shift
      ;;
  esac
done

coyote_resolve_facts
project_root="$(resolve_project_root)"
platform="${FDEV_NAME:-u280}"

image="${image_arg:-${FPGA_BITSTREAM:-}}"

if [ -z "$image" ]; then
  echo "ERROR: deploy-hw requires an explicit image path or FPGA_BITSTREAM." >&2
  usage
  exit 1
fi

if [ -z "${FPGA_BDF:-}" ]; then
  echo "ERROR: no endpoint BDF: pass --board <name> or --bdf <bdf>, or set FPGA_BDF." >&2
  exit 1
fi

if [ ! -f "$image" ] && [ -f "$project_root/$image" ]; then
  image="$project_root/$image"
fi
if [ ! -f "$image" ]; then
  echo "ERROR: bitstream not found: $image" >&2
  echo "Hint: pass an explicit image path, or set FPGA_BITSTREAM=/path/to/image.{bit,pdi}." >&2
  exit 1
fi

case "$image" in
  *.bit|*.pdi) ;;
  *)
    echo "ERROR: deploy-hw requires a full .bit or .pdi image: $image" >&2
    echo "Hint: load application partials with reconfigure-app instead." >&2
    exit 1
    ;;
esac

case "$step_timeout_s" in
  ''|*[!0-9]*)
    echo "ERROR: --timeout must be a non-negative integer (seconds)." >&2
    exit 1
    ;;
esac

case "$program_timeout_s" in
  ''|*[!0-9]*)
    echo "ERROR: --program-timeout must be a non-negative integer (seconds)." >&2
    exit 1
    ;;
esac

target_platform="$(resolve_target_platform 2>/dev/null || true)"
if [ -z "$target_platform" ]; then
  echo "ERROR: could not determine TARGET_PLATFORM. Set TARGET_PLATFORM explicitly or use a platform devshell." >&2
  exit 1
fi

default_driver_package=""
driver_ko=""
if [ "$no_driver" = 1 ]; then
  if [ -n "$driver_arg" ]; then
    echo "ERROR: --no-driver and --driver exclude each other." >&2
    exit 1
  fi
  coyote_driver_origin="--no-driver"
elif [ -n "$driver_arg" ]; then
  driver_ko="$driver_arg"
  coyote_driver_origin="--driver"
elif [ -n "${COYOTE_DRIVER_KO:-}" ]; then
  driver_ko="$COYOTE_DRIVER_KO"
  coyote_driver_origin="COYOTE_DRIVER_KO"
else
  default_driver_package="$(resolve_driver_package_name "$target_platform" 2>/dev/null || true)"
  driver_ko="$(resolve_default_driver_ko_from_package "$target_platform" 2>/dev/null || true)"
  coyote_driver_origin="package ${default_driver_package:-unknown}"
fi

if [ "$no_driver" = 0 ] && [ ! -f "$driver_ko" ]; then
  echo "ERROR: driver module not found: ${driver_ko:-(none)} ($coyote_driver_origin)" >&2
  if [ -n "$default_driver_package" ]; then
    echo "Build it first with: $(driver_build_hint_for_target_platform "$target_platform")," \
      "or pass one with --driver <ko>." >&2
  fi
  exit 1
fi
# All driver/endpoint checks must precede unload, reset, or programming.
if [ "$no_driver" = 1 ]; then
  echo "Driver module: none (--no-driver); deploy-hw stops before insmod." >&2
  coyote_unload_preflight
  # Without a driver to load, the endpoint must stay unbound after each rescan.
  module_name="-"
else
  echo "Driver module: $driver_ko ($coyote_driver_origin)" >&2
  coyote_driver_preflight "$driver_ko" --before-programming
  coyote_unload_preflight
  if [[ "$image" == *rdma* || "$image" == *tcp* ]] && [ -z "${COYOTE_DRIVER_ARGS:-}" ]; then
    echo "ERROR: network bitstream requires COYOTE_DRIVER_ARGS." >&2
    exit 1
  fi
  # Set by coyote_driver_preflight.
  # shellcheck disable=SC2154
  module_name="$requested_module"
fi
coyote_record_other_fpgas

program_cmd_argv=()
# Split --program-cmd into argv without using a shell wrapper.
# Example: --program-cmd "program-cli --flag value"
read -r -a program_cmd_argv <<< "$program_cmd"
if [ "${#program_cmd_argv[@]}" -eq 0 ] || [ -z "${program_cmd_argv[0]}" ]; then
  echo "ERROR: --program-cmd resolved to an empty command." >&2
  exit 1
fi

if [ "${coyote_dry_run:-0}" = 1 ]; then
  echo "Dry run: the checks passed. deploy-hw would run, in order:"
  if [ "$hog_enabled" -eq 1 ]; then
    coyote_fpgahog_binary >/dev/null
    echo "claim (reuses a claim you hold and leaves it alone; otherwise a new claim," \
      "released on failure$([ "$release_on_success" = 0 ] || echo " and on success"))"
    coyote_would_run sudo fpgahog reservation acquire --bdf "$FPGA_BDF" --token NEW-UUID \
      --expiry "$hog_expiry"
  fi
  echo "[1/7] unload driver"
  if [ -n "$current_module" ]; then
    coyote_would_run sudo rmmod "$current_module"
  else
    echo "  no Coyote driver is bound to $FPGA_BDF; nothing to unload"
  fi
  mapfile -t hot_reset_args < <(coyote_hot_reset_args)
  resolve_root_port_power
  root_port_power_orig=""
  if [ ! -e "$root_port_power" ]; then
    echo "root port $root_port has no runtime PM control; not held runtime-active"
  elif [ "$(<"$root_port_power")" = on ]; then
    echo "root port $root_port is already runtime-active (power/control on); left alone"
  else
    root_port_power_orig="$(<"$root_port_power")"
    echo "hold root port $root_port runtime-active until [6/7]"
    printf 'would run: echo on | sudo tee %q\n' "$root_port_power"
  fi
  echo "[2/7] hot reset of port $(coyote_parent_port), then rescan"
  coyote_would_run hot-reset "${hot_reset_args[@]}" "$FPGA_BDF"
  echo "[3/7] program the FPGA"
  if [ "$program_cmd" = program-cli ]; then
    program-cli --dry-run "$image"
  else
    coyote_would_run "${program_cmd_argv[@]}" "$image"
  fi
  echo "[4/7] hot reset of port $(coyote_parent_port), then rescan"
  coyote_would_run hot-reset "${hot_reset_args[@]}" "$FPGA_BDF"
  echo "[5/7] hugepages"
  coyote_would_run sudo sysctl -w \
    "vm.nr_hugepages=${FPGA_NIX_HUGEPAGES:-${COYOTE_NIX_HUGEPAGES:-${COYOTE_HUGEPAGES:-1024}}}"
  echo "[6/7] insert driver"
  if [ "$no_driver" = 1 ]; then
    echo "  skipped (--no-driver)"
  elif [[ "$image" == *rdma* || "$image" == *tcp* ]]; then
    if [[ "$image" == *tcp* ]]; then
      coyote_would_run sudo modprobe ice
    fi
    # shellcheck disable=SC2086
    coyote_would_run sudo insmod "$driver_ko" $COYOTE_DRIVER_ARGS
  else
    coyote_would_run sudo insmod "$driver_ko"
  fi
  if [ -n "$root_port_power_orig" ]; then
    echo "restore root port $root_port (also on failure)"
    printf 'would run: echo %q | sudo tee %q\n' "$root_port_power_orig" "$root_port_power"
  fi
  if [ "$hog_enabled" -eq 1 ] && [ "$no_driver" = 0 ]; then
    coyote_would_run sudo fpgahog reservation verify --bdf "$FPGA_BDF"
  fi
  exit 0
fi

if [ "$hog_enabled" -eq 1 ]; then
  coyote_fpgahog_setup
  hog_token="$(uuidgen)"
  hog_state=acquiring
  trap cleanup_deploy EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
  coyote_acquire_claim "$hog_token" "$hog_expiry"
  # Set by coyote_acquire_claim.
  # shellcheck disable=SC2154
  hog_state="$coyote_claim_state" hog_receipt="$coyote_claim_receipt"
  if [ "$hog_state" = reused ]; then
    echo "Using the claim you already hold on $FPGA_BDF; deploy-hw leaves it alone."
  fi
fi

log_v "Deploy config: platform=$platform driver platform=$target_platform"
log_v "Image: $image"
log_v "BDF: $FPGA_BDF"
log_v "Driver module: $driver_ko"
log_v "Timeouts: step=${step_timeout_s}s program=${program_timeout_s}s"
log_vv "Program command: ${program_cmd_argv[*]}"

run_step "[1/7] unloading driver" "$step_timeout_s" unload-driver
trap cleanup_deploy EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
hold_root_port_power
run_step "[2/7] hot reset (pre-program)" "$step_timeout_s" hot-reset
coyote_post_rescan_check "the pre-program hot reset" "$module_name"
run_step "[3/7] programming FPGA" "$program_timeout_s" "${program_cmd_argv[@]}" "$image"
run_step "[4/7] hot reset (post-program)" "$step_timeout_s" hot-reset
coyote_post_rescan_check "the post-program hot reset" "$module_name"
run_step "[5/7] setting hugepages" "$step_timeout_s" set-hugepages
if [ "$no_driver" = 1 ]; then
  echo "[6/7] driver not loaded (--no-driver). Load it with: insert-driver --bdf $FPGA_BDF --driver <ko>"
else
  run_step "[6/7] inserting driver" "$step_timeout_s" insert-driver "$driver_ko" "$image"
fi
restore_root_port_power
if [ "$no_driver" = 0 ]; then
  coyote_check_other_fpgas "driver insertion"
fi
if [ "$hog_enabled" -eq 1 ]; then
  if [ "$no_driver" = 1 ]; then
    # The device nodes appear with the driver, so enforcement is verified only then.
    echo "The claim's device nodes appear with the driver; after loading it, run:" \
      "sudo fpgahog reservation verify --bdf $FPGA_BDF"
  else
    # Reloading the driver recreates device nodes; reapply and verify enforcement.
    "${hog_command[@]}" reservation verify --bdf "$FPGA_BDF"
  fi
  if [ "$release_on_success" = 1 ] && [ "$hog_state" = created ]; then
    coyote_release_claim "$hog_token"
    echo "Released the claim deploy-hw created."
  elif [ "$release_on_success" = 1 ]; then
    echo "Not releasing the claim you already held: deploy-hw did not create it."
  else
    printf '%s\n' "$hog_receipt"
  fi
fi
echo "[7/7] complete."
