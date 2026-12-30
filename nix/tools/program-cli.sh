usage() {
  echo "Usage: program-cli [--board <name>] image.bit|image.pdi" >&2
  echo "Program an FPGA image with Vivado. Pass an image path explicitly, or set FPGA_BITSTREAM." >&2
  coyote_hw_options_help
}

original_args=("$@")
positional=()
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
set -- "${positional[@]}"

if [ $# -gt 1 ]; then
  usage
  exit 1
fi

# A dry run only checks the image, so it needs no Xilinx shell.
if [ "${coyote_dry_run:-0}" = 0 ]; then
  activate_xilinx program-cli "${original_args[@]}"
fi
coyote_resolve_facts

project_root="$(resolve_project_root)"
platform="${FDEV_NAME:-u280}"
image="${1:-${FPGA_BITSTREAM:-}}"

if [ -z "$image" ]; then
  echo "ERROR: program-cli requires an explicit image path or FPGA_BITSTREAM." >&2
  usage
  exit 1
fi

# Images may be given relative to the project root.
if [ ! -f "$image" ] && [ -f "$project_root/$image" ]; then
  image="$project_root/$image"
fi

# Programming itself, including hw_server ownership and locking, is done by
# fpga-nix. Coyote keeps its platform-based port default and lock location.
hw_server_port="$(coyote_nix_hw_server_port)"
lock_platform="${platform//[^a-zA-Z0-9_.-]/_}"
export FPGA_NIX_HW_SERVER_PORT="$hw_server_port"
default_lock="/tmp/coyote-program-cli-$lock_platform-$hw_server_port.lock"
export FPGA_NIX_PROGRAM_LOCK_DIR="${COYOTE_NIX_PROGRAM_LOCK_DIR:-$default_lock}"
export FPGA_NIX_BUILD_ROOT="${COYOTE_NIX_BUILD_ROOT:-$project_root/.build}"

if [ "${coyote_dry_run:-0}" = 1 ]; then
  if [ ! -f "$image" ]; then
    echo "ERROR: image not found: $image" >&2
    exit 1
  fi
  case "$image" in
    *.bit | *.pdi) ;;
    *)
      echo "ERROR: image must be a .bit or .pdi file: $image" >&2
      exit 1
      ;;
  esac
  if [ -z "${FPGA_PART_HINT:-}" ]; then
    echo "Note: FPGA_PART_HINT is unset here; program-fpga needs it (the Xilinx dev shell sets it)." >&2
  fi
  echo "Dry run: hw_server port $hw_server_port, lock $FPGA_NIX_PROGRAM_LOCK_DIR," \
    "JTAG target ${FPGA_JTAG_TARGET:-(any)}, part ${FPGA_PART_HINT:-(unset)}."
  coyote_would_run program-fpga "$image"
  exit 0
fi

exec program-fpga "$image"
