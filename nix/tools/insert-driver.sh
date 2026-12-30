usage() {
  echo "Usage: insert-driver [--board <name> | --bdf <bdf>] [--driver <ko> | ko_path] [image_hint]" >&2
  echo "Insert the Coyote kernel driver. If ko_path is omitted, COYOTE_DRIVER_KO or the active dev shell/package defaults are used." >&2
  coyote_hw_options_help
}

positional=()
driver_flag=""
while [ $# -gt 0 ]; do
  if coyote_hw_option "$@"; then
    shift "${coyote_hw_shift:?}"
    continue
  fi
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --driver)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        echo "ERROR: --driver requires a .ko path" >&2
        exit 1
      fi
      driver_flag="$2"
      shift 2
      ;;
    --driver=*)
      driver_flag="${1#--driver=}"
      shift
      ;;
    --)
      shift
      positional+=("$@")
      break
      ;;
    -*)
      echo "ERROR: unknown option: $1" >&2
      usage
      exit 1
      ;;
    *)
      positional+=("$1")
      shift
      ;;
  esac
done
# With --driver, the only positional argument is the image hint.
if [ -n "$driver_flag" ]; then
  if [ "${#positional[@]}" -gt 1 ]; then
    usage
    exit 1
  fi
  positional=("$driver_flag" "${positional[@]}")
fi
set -- "${positional[@]}"

if [ $# -gt 2 ]; then
  usage
  exit 1
fi

coyote_resolve_facts
coyote_endpoint_preflight

target_platform="$(resolve_target_platform 2>/dev/null || true)"
if [ -z "$target_platform" ]; then
  echo "ERROR: could not determine TARGET_PLATFORM. Set TARGET_PLATFORM explicitly or use a platform devshell." >&2
  exit 1
fi

default_driver_package=""
ko_path=""
if [ -n "$driver_flag" ]; then
  ko_path="$driver_flag"
  coyote_driver_origin="--driver"
elif [ $# -ge 1 ]; then
  ko_path="$1"
  coyote_driver_origin="argument"
elif [ -n "${COYOTE_DRIVER_KO:-}" ]; then
  ko_path="$COYOTE_DRIVER_KO"
  coyote_driver_origin="COYOTE_DRIVER_KO"
else
  default_driver_package="$(resolve_driver_package_name "$target_platform" 2>/dev/null || true)"
  if [ -n "$default_driver_package" ]; then
    ko_path="$(resolve_default_driver_ko_from_package "$target_platform" 2>/dev/null || true)"
  fi
  coyote_driver_origin="package ${default_driver_package:-unknown}"
fi

image_hint="${2:-${IMAGE_HINT:-}}"
if [ ! -f "$ko_path" ]; then
  echo "ERROR: driver module not found: ${ko_path:-(none)} ($coyote_driver_origin)" >&2
  if [ -n "$default_driver_package" ]; then
    echo "Default driver package checked: $default_driver_package" >&2
  fi
  echo "Hint: pass an explicit .ko path, set COYOTE_DRIVER_PACKAGE=<package>, or build the driver package with $(driver_build_hint_for_target_platform "$target_platform")." >&2
  exit 1
fi

coyote_driver_preflight "$ko_path"
# Set from the actual KO by coyote_driver_preflight in the shared prelude.
# shellcheck disable=SC2154
module_name="$requested_module"
if coyote_driver_loaded "$module_name" || [ -n "$(coyote_bound_driver "$FPGA_BDF")" ]; then
  echo "ERROR: $module_name is already loaded or endpoint is bound; explicitly unload before insertion." >&2
  exit 1
fi
ready_timeout_s="${COYOTE_NIX_INSERT_DRIVER_READY_TIMEOUT_S:-10}"
ready_poll_s="${COYOTE_NIX_INSERT_DRIVER_READY_POLL_S:-0.2}"

is_driver_ready() {
  [ "$(coyote_bound_driver "$FPGA_BDF")" = "$module_name" ]
}

wait_for_driver_ready() {
  local deadline now
  deadline=$(( $(date +%s) + ready_timeout_s ))

  while :; do
    if is_driver_ready; then
      return 0
    fi

    now=$(date +%s)
    if [ "$now" -ge "$deadline" ]; then
      return 1
    fi

    sleep "$ready_poll_s"
  done
}

host="$(hostname)"
mode="host"
if [[ "$image_hint" == *"rdma"* ]] || [[ "$image_hint" == *"tcp"* ]]; then
  mode="network"
fi

driver_args=""
if [ "$mode" = "network" ]; then
  if [ -n "${COYOTE_DRIVER_ARGS:-}" ]; then
    driver_args="${COYOTE_DRIVER_ARGS}"
  else
    echo "ERROR: network bitstream detected but COYOTE_DRIVER_ARGS is not set for host: $host" >&2
    echo "Set COYOTE_DRIVER_ARGS='ip_addr=... mac_addr=...' and rerun." >&2
    exit 1
  fi
  if [[ "$image_hint" == *"tcp"* ]]; then
    echo "TCP bitstream."
    if [ "${coyote_dry_run:-0}" = 1 ]; then
      coyote_would_run sudo modprobe ice
    else
      sudo modprobe ice 2>/dev/null || true
      sleep 2
    fi
  else
    echo "RDMA bitstream."
  fi
else
  echo "Host bitstream."
fi

if [ "${coyote_dry_run:-0}" = 1 ]; then
  # shellcheck disable=SC2086
  coyote_would_run sudo insmod "$ko_path" $driver_args
  exit 0
fi

# insmod registers the driver's PCI aliases kernel-wide: other matching unbound
# endpoints may also bind. The selected-endpoint checks do not restrict probing.
set +e
if [ -n "$driver_args" ]; then
  # shellcheck disable=SC2086
  insmod_out="$(sudo insmod "$ko_path" $driver_args 2>&1)"
else
  insmod_out="$(sudo insmod "$ko_path" 2>&1)"
fi
insmod_rc=$?
set -e

if [ "$insmod_rc" -ne 0 ]; then
  [ -n "$insmod_out" ] && printf '%s\n' "$insmod_out" >&2
  echo "ERROR: failed to insert driver module: $ko_path" >&2
  exit "$insmod_rc"
fi

if ! wait_for_driver_ready; then
  bound_driver="$(coyote_bound_driver "$FPGA_BDF")"
  echo "ERROR: driver module loaded, but $module_name did not bind to $FPGA_BDF (current driver: ${bound_driver:-none})." >&2
  echo "Hint: inspect sudo dmesg for probe errors such as failed XDMA engine detection." >&2
  exit 1
fi

echo "Driver $module_name loaded and bound."
