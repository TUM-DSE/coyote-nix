set -euo pipefail

# Canonical PCI domain:bus:device.function, including the PCI device-number limit.
coyote_normalize_bdf() {
  local bdf="${1,,}"
  if [[ ! "$bdf" =~ ^([0-9a-f]{4}:)?[0-9a-f]{2}:[01][0-9a-f]\.[0-7]$ ]]; then
    echo "ERROR: invalid or missing FPGA_BDF: $1" >&2
    return 1
  fi
  if [ "${#bdf}" -eq 7 ]; then bdf="0000:$bdf"; fi
  printf '%s\n' "$bdf"
}

coyote_bound_driver() {
  local link="/sys/bus/pci/devices/$1/driver"
  if [ -L "$link" ]; then
    basename "$(readlink -f "$link")"
  fi
}

coyote_supported_module() {
  case "$1" in
    coyote_driver|coyote_driver_ultrascale_plus|coyote_driver_versal) return 0 ;;
    *) return 1 ;;
  esac
}

coyote_endpoint_preflight() {
  local owner
  FPGA_BDF="$(coyote_normalize_bdf "${FPGA_BDF:-}")" || return 1
  export FPGA_BDF
  if [ ! -e "/sys/bus/pci/devices/$FPGA_BDF" ]; then
    echo "ERROR: selected endpoint $FPGA_BDF is absent." >&2
    return 1
  fi
  owner="$(coyote_bound_driver "$FPGA_BDF")" || return 1
  if [ -n "$owner" ] && ! coyote_supported_module "$owner"; then
    echo "ERROR: selected endpoint $FPGA_BDF belongs to another driver: $owner" >&2
    return 1
  fi
}

coyote_driver_loaded() {
  [ -d "/sys/module/$1" ]
}

# rmmod is module-wide: never remove a driver serving another endpoint.
coyote_unload_preflight() {
  local path
  coyote_endpoint_preflight || return 1
  current_module="$(coyote_bound_driver "$FPGA_BDF")" || return 1
  [ -n "$current_module" ] || return 0
  for path in /sys/bus/pci/drivers/"$current_module"/????:??:??.?; do
    [ -e "$path" ] || continue
    if [ "${path##*/}" != "$FPGA_BDF" ]; then
      echo "ERROR: $current_module also serves ${path##*/}; refusing module-wide unload." >&2
      return 1
    fi
  done
}

# Check the actual module, not its filename or a package/configuration sidecar.
# This allows an existing selected binding; insertion adds its own reload guard.
# With --before-programming, the endpoint's current IDs bind the module only if a
# Coyote driver serves it; insertion checks the programmed endpoint in any case.
coyote_driver_preflight() {
  local ko="$1" before_programming=0 name vermagic release running
  if [ "${2:-}" = --before-programming ]; then before_programming=1; fi
  [ -f "$ko" ] || { echo "ERROR: driver module not found: $ko" >&2; return 1; }
  name="$(modinfo -F name "$ko")" || return 1
  if ! coyote_supported_module "$name"; then
    echo "ERROR: unsupported Coyote module name: $name" >&2
    return 1
  fi
  vermagic="$(modinfo -F vermagic "$ko")" || return 1
  running="$(uname -r)" || return 1
  # Validate the release token, not architecture-specific vermagic flags.
  release="${vermagic%%[[:space:]]*}"
  if [[ ! "$running" =~ ^[0-9][A-Za-z0-9._+-]*$ ]] ||
     [[ ! "$release" =~ ^[0-9][A-Za-z0-9._+-]*$ ]] ||
     [[ "$vermagic" == *$'\n'* || "$vermagic" == *$'\r'* ]]; then
    echo "ERROR: malformed or empty kernel release/vermagic." >&2
    return 1
  fi
  if [ "$release" != "$running" ]; then
    echo "ERROR: module kernel $release does not match running kernel $running." >&2
    return 1
  fi
  coyote_endpoint_preflight || return 1
  coyote_module_alias_preflight "$ko" "$before_programming" || return 1
  requested_module="$name"
  # Deployment may reload the selected binding, but must not disrupt it only
  # to discover that the requested module is already loaded elsewhere.
  if coyote_driver_loaded "$requested_module" &&
     [ "$(coyote_bound_driver "$FPGA_BDF")" != "$requested_module" ]; then
    echo "ERROR: requested module $requested_module is already loaded outside the selected binding." >&2
    return 1
  fi
}

coyote_module_alias_preflight() {
  local before_programming="${2:-0}" aliases alias modalias matched=0
  modalias="$(<"/sys/bus/pci/devices/$FPGA_BDF/modalias")" || return 1
  if [[ ! "$modalias" =~ ^pci:v[0-9A-Fa-f]{8}d[0-9A-Fa-f]{8}sv[0-9A-Fa-f]{8}sd[0-9A-Fa-f]{8}bc[0-9A-Fa-f]{2}sc[0-9A-Fa-f]{2}i[0-9A-Fa-f]{2}$ ]]; then
    echo "ERROR: malformed or missing PCI modalias for $FPGA_BDF." >&2
    return 1
  fi
  aliases="$(modinfo -F alias "$1")" || return 1
  while IFS= read -r alias; do
    # PCI aliases emitted by modpost use hex digits and glob wildcards.
    # Reject malformed metadata, never interpret it as shell code.
    if [[ ! "$alias" =~ ^pci:v[0-9A-Fa-f*?]+d[0-9A-Fa-f*?]+sv[0-9A-Fa-f*?]+sd[0-9A-Fa-f*?]+bc[0-9A-Fa-f*?]+sc[0-9A-Fa-f*?]+i[0-9A-Fa-f*?]+$ ]]; then
      echo "ERROR: malformed or missing module PCI alias: $alias" >&2
      return 1
    fi
    # shellcheck disable=SC2053
    [[ "$modalias" == $alias ]] && matched=1
  done <<< "$aliases"
  # Programming replaces the endpoint's IDs. An endpoint no Coyote driver serves
  # may still run another image, such as the card's factory image.
  if [ "$matched" != 1 ] && [ "$before_programming" = 1 ] &&
     [ -z "$(coyote_bound_driver "$FPGA_BDF")" ]; then
    echo "Endpoint $FPGA_BDF has no Coyote driver; module PCI aliases are checked after programming." >&2
    return 0
  fi
  if [ "$matched" != 1 ]; then
    echo "ERROR: module PCI aliases do not match selected endpoint $FPGA_BDF." >&2
    return 1
  fi
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: required command not found: $1" >&2
    exit 1
  fi
}

coyote_nix_hw_server_port() {
  if [ -n "${FPGA_NIX_HW_SERVER_PORT:-}" ]; then
    printf '%s\n' "$FPGA_NIX_HW_SERVER_PORT"
    return 0
  fi
  if [ -n "${COYOTE_NIX_HW_SERVER_PORT:-}" ]; then
    printf '%s\n' "$COYOTE_NIX_HW_SERVER_PORT"
    return 0
  fi
  if [ -n "${HW_SERVER_PORT:-}" ]; then
    printf '%s\n' "$HW_SERVER_PORT"
    return 0
  fi

  case "${FDEV_NAME:-${COYOTE_NIX_PLATFORM:-}}" in
    v80|*v80*|versal|*versal*) printf '%s\n' 3122 ;;
    *) printf '%s\n' 3121 ;;
  esac
}

resolve_project_root() {
  if git_root=$(git rev-parse --show-toplevel 2>/dev/null); then
    echo "$git_root"
    return 0
  fi
  echo "$PWD"
}

resolve_flake_ref() {
  local project_root

  project_root="$(resolve_project_root)"
  if [ -f "$project_root/flake.nix" ]; then
    echo "$project_root"
  else
    echo "."
  fi
}

coyote_nix_platform_family() {
  case "$1" in
    v80|*v80*|versal|*versal*) echo "versal" ;;
    u280|*u280*|ultrascale|*ultrascale*) echo "ultrascale" ;;
    *) return 1 ;;
  esac
}

default_fpga_package_for_platform() {
  local family
  family="$(coyote_nix_platform_family "$1")" || return 1

  case "$family" in
    versal)
      [ -n "${COYOTE_NIX_VERSAL_FPGA_PACKAGE:-}" ] || return 1
      echo "$COYOTE_NIX_VERSAL_FPGA_PACKAGE"
      ;;
    ultrascale)
      [ -n "${COYOTE_NIX_ULTRASCALE_FPGA_PACKAGE:-}" ] || return 1
      echo "$COYOTE_NIX_ULTRASCALE_FPGA_PACKAGE"
      ;;
    *) return 1 ;;
  esac
}

default_fpga_artifact_for_platform() {
  local family
  family="$(coyote_nix_platform_family "$1")" || family="ultrascale"

  case "$family" in
    versal)
      echo "${COYOTE_NIX_VERSAL_FPGA_ARTIFACT:-cyt_top.pdi}"
      ;;
    *)
      echo "${COYOTE_NIX_ULTRASCALE_FPGA_ARTIFACT:-cyt_top.bit}"
      ;;
  esac
}

default_target_platform_for_platform() {
  case "$1" in
    v80|*v80*|versal|*versal*)
      echo "versal"
      ;;
    u280|*u280*|ultrascale|*ultrascale*)
      echo "ultrascale_plus"
      ;;
    *)
      return 1
      ;;
  esac
}

resolve_target_platform() {
  if [ -n "${TARGET_PLATFORM:-}" ]; then
    echo "$TARGET_PLATFORM"
    return 0
  fi

  if [ -n "${COYOTE_NIX_TARGET_PLATFORM:-}" ]; then
    echo "$COYOTE_NIX_TARGET_PLATFORM"
    return 0
  fi

  default_target_platform_for_platform "${COYOTE_NIX_PLATFORM:-${FDEV_NAME:-}}"
}

resolve_fpga_package_name() {
  local platform="$1"

  if [ -n "${FPGA_PACKAGE:-}" ]; then
    echo "$FPGA_PACKAGE"
    return 0
  fi

  if [ -n "${COYOTE_NIX_FPGA_PACKAGE:-}" ]; then
    echo "$COYOTE_NIX_FPGA_PACKAGE"
    return 0
  fi

  default_fpga_package_for_platform "$platform"
}

resolve_fpga_package_output() {
  local platform="$1"
  local flake_ref package

  flake_ref="$(resolve_flake_ref)"
  package="$(resolve_fpga_package_name "$platform")" || return 1
  nix build --no-link --print-out-paths "$flake_ref#$package"
}

resolve_default_fpga_image_from_package() {
  local platform="$1"
  local package_out artifact

  package_out="$(resolve_fpga_package_output "$platform")" || return 1
  artifact="$(default_fpga_artifact_for_platform "$platform")"
  echo "$package_out/bitstreams/$artifact"
}

current_host_name() {
  if [ -n "${COYOTE_HOST_NAME:-}" ]; then
    echo "$COYOTE_HOST_NAME"
    return 0
  fi

  hostname -s 2>/dev/null || hostname
}

default_driver_package_for_target_platform() {
  local host prefix

  host="$(current_host_name)"
  prefix="${COYOTE_NIX_DRIVER_PACKAGE_PREFIX:-coyote-driver}"
  case "$1" in
    versal)
      echo "$prefix-versal-$host"
      ;;
    ultrascale_plus)
      echo "$prefix-ultrascale_plus-$host"
      ;;
    *)
      return 1
      ;;
  esac
}

resolve_driver_package_name() {
  local target_platform="$1"

  if [ -n "${COYOTE_DRIVER_PACKAGE:-}" ]; then
    echo "$COYOTE_DRIVER_PACKAGE"
    return 0
  fi

  if [ -n "${COYOTE_NIX_DRIVER_PACKAGE:-}" ]; then
    echo "$COYOTE_NIX_DRIVER_PACKAGE"
    return 0
  fi

  default_driver_package_for_target_platform "$target_platform"
}

resolve_driver_package_output() {
  local target_platform="$1"
  local flake_ref package

  flake_ref="$(resolve_flake_ref)"
  package="$(resolve_driver_package_name "$target_platform")" || return 1
  nix build --no-link --print-out-paths "$flake_ref#$package"
}

resolve_default_driver_ko_from_package() {
  local target_platform="$1"
  local package_out ko
  local -a candidates=()

  package_out="$(resolve_driver_package_output "$target_platform")" || return 1
  for ko in "$package_out"/*.ko; do
    [ -f "$ko" ] || continue
    candidates+=("$ko")
  done
  if [ "${#candidates[@]}" -ne 1 ]; then
    echo "ERROR: expected exactly one driver .ko in $package_out; found ${#candidates[@]}." >&2
    return 1
  fi
  printf '%s\n' "${candidates[0]}"
}

driver_build_hint_for_target_platform() {
  local target_platform="$1"
  local default_driver_package

  default_driver_package="$(resolve_driver_package_name "$target_platform" 2>/dev/null || true)"
  echo "nix build .#${default_driver_package:-coyote-driver-<target-platform>-<host>}"
}

activate_xilinx() {
  local cmd="$1"
  shift || true

  if [ "${COYOTE_NIX_IN_XILINX_DEVSHELL:-0}" = "1" ]; then
    return 0
  fi

  local project_root flake_ref shell_name selector family env_shell_var
  project_root="$(resolve_project_root)"
  flake_ref="."
  if [ -f "$project_root/flake.nix" ]; then
    flake_ref="$project_root"
  fi

  selector="${COYOTE_NIX_PLATFORM:-${FDEV_NAME:-}}"
  family="$(coyote_nix_platform_family "$selector" 2>/dev/null || echo ultrascale)"
  env_shell_var="COYOTE_NIX_${family^^}_DEVSHELL"
  shell_name="${COYOTE_NIX_XILINX_DEVSHELL:-}"
  if [ -z "$shell_name" ]; then
    shell_name="${!env_shell_var:-$family}"
  fi

  exec nix develop "$flake_ref#$shell_name" -c env COYOTE_NIX_IN_XILINX_DEVSHELL=1 "$cmd" "$@"
}
