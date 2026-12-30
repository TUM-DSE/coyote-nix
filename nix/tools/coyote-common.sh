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
  coyote_root_port_preflight
}

# A known root port must be the endpoint's parent. Otherwise the BDF or the
# root port is wrong, and resetting the port would hit some other device.
coyote_root_port_preflight() {
  local expected actual
  [ -n "${FPGA_ROOT_PORT:-}" ] || return 0
  expected="$(coyote_normalize_bdf "$FPGA_ROOT_PORT" 2>/dev/null)" || {
    echo "ERROR: invalid root port: $FPGA_ROOT_PORT" >&2
    return 1
  }
  actual="$(readlink -f "/sys/bus/pci/devices/$FPGA_BDF")" || return 1
  actual="$(basename "$(dirname "$actual")")"
  if [ "$actual" != "$expected" ]; then
    echo "ERROR: endpoint $FPGA_BDF sits below $actual, not below root port $expected" \
      "($(coyote_fact_source_of root-port)). The BDF or the root port is wrong." >&2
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
    coyote_kernel_mismatch "$ko" "$release" "$running"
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

# Where the driver module came from, for messages: set by the tools.
coyote_driver_origin="${coyote_driver_origin:-}"

# Say what is wrong and what to do when a module was built for another kernel.
coyote_kernel_mismatch() {
  local ko="$1" release="$2" running="$3" configured="" path version="" revision=""
  for path in /run/current-system/kernel-modules/lib/modules/*; do
    [ -d "$path" ] && configured="${path##*/}"
  done
  if command -v nixos-version >/dev/null 2>&1; then
    version="$(nixos-version 2>/dev/null || true)"
    revision="$(nixos-version --configuration-revision 2>/dev/null || true)"
  fi
  {
    echo "ERROR: the driver module was built for kernel $release, but this host runs $running."
    echo "  module:          $ko${coyote_driver_origin:+ ($coyote_driver_origin)}"
    echo "  running kernel:  $running"
    if [ -n "$configured" ]; then
      echo "  current system:  kernel $configured (/run/current-system)"
    fi
    if [ -n "$version" ]; then
      echo "  NixOS:           $version, configuration revision ${revision:-not recorded}"
    fi
    echo "Fix one of:"
    if [ -n "$configured" ] && [ "$configured" != "$running" ]; then
      echo "  - reboot into the current system's kernel $configured"
    fi
    echo "  - update doctor-cluster-config so the site's driver package is built for $running"
    echo "  - pass a driver built for $running: --driver <ko> or COYOTE_DRIVER_KO=<ko>"
  } >&2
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

# Board facts and the hardware options every hardware tool takes.
#
# With --board <name> (or COYOTE_NIX_BOARD) a tool looks up the facts of that
# FPGA on this host (COYOTE_HOST_NAME or the short host name) in the site's
# board facts, a JSON file of doctor-cluster-xilinx's `hosts` that mkTools
# writes and passes as COYOTE_NIX_BOARD_FACTS. Every fact can be set
# separately by flag or environment variable, and an explicit value wins over
# the looked-up one. Resolved values are exported under the first variable
# name, so the tools a tool runs see the same values.
#
# Each entry: fact name (also the flag name), variables, JSON key.
coyote_fact_table=(
  "bdf|FPGA_BDF|bdf"
  "target-platform|TARGET_PLATFORM COYOTE_NIX_TARGET_PLATFORM|targetPlatform"
  "part-hint|FPGA_PART_HINT|partHint"
  "root-port|FPGA_ROOT_PORT|rootPort"
  "rescan|FPGA_NIX_HOT_RESET_RESCAN_METHOD|rescanMethod"
  "jtag-target|FPGA_JTAG_TARGET|jtagTarget"
  "hw-server-port|FPGA_NIX_HW_SERVER_PORT COYOTE_NIX_HW_SERVER_PORT HW_SERVER_PORT|hwServerPort"
  "uarts|COYOTE_NIX_UARTS|uarts"
  "other-fpgas|COYOTE_NIX_OTHER_FPGAS|otherFpgas"
)
declare -gA coyote_fact_flag=() coyote_fact_value=() coyote_fact_source=()
coyote_board_flag=""
# With --dry-run, a tool runs its read-only checks and prints the commands that
# would change the host or the board instead of running them.
coyote_dry_run=0
# Read by the tools after coyote_hw_option.
# shellcheck disable=SC2034
coyote_hw_shift=0

coyote_hw_options_help() {
  cat >&2 <<'HELP'
  --dry-run                run the read-only checks and print the commands that would change
                           the host or the board, without running them
Board facts (looked up with --board, each overridable by flag or variable):
  --board <name>           FPGA on this host in the site's board facts (COYOTE_NIX_BOARD)
  --bdf <bdf>              PCI endpoint (FPGA_BDF)
  --target-platform <p>    Coyote driver platform (TARGET_PLATFORM)
  --part-hint <part>       device part substring (FPGA_PART_HINT)
  --root-port <bdf>        PCIe port above the endpoint (FPGA_ROOT_PORT)
  --rescan <method>        hot-reset rescan: endpoint or root-port (FPGA_NIX_HOT_RESET_RESCAN_METHOD)
  --jtag-target <name>     JTAG target filter (FPGA_JTAG_TARGET)
  --hw-server-port <port>  hw_server port (FPGA_NIX_HW_SERVER_PORT, COYOTE_NIX_HW_SERVER_PORT)
  --uarts <devices>        the board's UARTs, space separated (COYOTE_NIX_UARTS)
  --other-fpgas <list>     the host's other FPGAs, "bdf[=expected-driver] ..." (COYOTE_NIX_OTHER_FPGAS)
HELP
}

# Parse one hardware option at "$@". Sets coyote_hw_shift to the number of
# arguments used; returns 1 if "$1" is not a hardware option.
# shellcheck disable=SC2034
coyote_hw_option() {
  local opt="$1" name="" entry fact value
  coyote_hw_shift=0
  case "$opt" in
    --dry-run)
      coyote_dry_run=1
      coyote_hw_shift=1
      return 0
      ;;
    --board | --board=*) name=board ;;
    --*)
      for entry in "${coyote_fact_table[@]}"; do
        fact="${entry%%|*}"
        if [ "$opt" = "--$fact" ] || [[ "$opt" == "--$fact="* ]]; then
          name="$fact"
          break
        fi
      done
      ;;
  esac
  [ -n "$name" ] || return 1
  if [[ "$opt" == *=* ]]; then
    value="${opt#*=}"
    coyote_hw_shift=1
  else
    if [ $# -lt 2 ]; then
      echo "ERROR: $opt requires a value" >&2
      exit 1
    fi
    value="$2"
    coyote_hw_shift=2
  fi
  if [ -z "$value" ]; then
    echo "ERROR: $opt requires a non-empty value" >&2
    exit 1
  fi
  if [ "$name" = board ]; then
    coyote_board_flag="$value"
  else
    coyote_fact_flag[$name]="$value"
  fi
}

coyote_fact_source_of() {
  printf '%s\n' "${coyote_fact_source[$1]:-unknown source}"
}

# Print "key<TAB>value" lines with the facts of board $1 on host $2.
coyote_board_facts_lookup() {
  local board="$1" host="$2" file="${COYOTE_NIX_BOARD_FACTS:-}" boards
  if [ -z "$file" ] || [ ! -r "$file" ]; then
    echo "ERROR: --board $board needs the site's board facts, but this tool has none" \
      "(COYOTE_NIX_BOARD_FACTS)." >&2
    return 1
  fi
  if ! jq -e --arg host "$host" --arg board "$board" \
    '.[$host].fpgas[$board] | type == "object"' "$file" >/dev/null; then
    boards="$(jq -r --arg host "$host" '(.[$host].fpgas // {}) | keys | join(", ")' "$file")"
    echo "ERROR: the site's board facts have no FPGA $board on host $host" \
      "(boards there: ${boards:-none}). Pass the facts explicitly instead." >&2
    return 1
  fi
  jq -r --arg host "$host" --arg board "$board" '
    .[$host].fpgas[$board] | to_entries[] |
    if .key == "uarts" then
      "uarts\t" + ([.value[] | .device + (if .role then "(" + .role + ")" else "" end)] | join(" "))
    elif .key == "otherFpgas" then
      "otherFpgas\t" + ([.value[] | .bdf + (if .expectedDriver then "=" + .expectedDriver else "" end)]
        | join(" "))
    elif (.value | type) == "string" or (.value | type) == "number" then
      .key + "\t" + (.value | tostring)
    else empty end' "$file"
}

# Resolve every fact: flag, then variable, then the board's looked-up fact.
coyote_resolve_facts() {
  local board="" board_source="" host="" origin="" entry fact vars key var value source
  local -A looked=()
  if [ -n "$coyote_board_flag" ]; then
    board="$coyote_board_flag"
    board_source="--board"
  elif [ -n "${COYOTE_NIX_BOARD:-}" ]; then
    board="$COYOTE_NIX_BOARD"
    board_source="COYOTE_NIX_BOARD"
  fi
  if [ -n "$board" ]; then
    host="$(current_host_name)"
    origin="doctor-cluster-xilinx $host.$board"
    while IFS=$'\t' read -r key value; do
      [ -n "$key" ] && looked[$key]="$value"
    done < <(coyote_board_facts_lookup "$board" "$host" || echo "lookup-failed")
    if [ -n "${looked[lookup-failed]+x}" ]; then
      exit 1
    fi
    if [ -n "${FDEV_NAME:-}" ] && [ "$FDEV_NAME" != "$board" ]; then
      echo "Note: board $board ($board_source) replaces FDEV_NAME=$FDEV_NAME." >&2
    fi
    export FDEV_NAME="$board" COYOTE_NIX_BOARD="$board"
  fi

  for entry in "${coyote_fact_table[@]}"; do
    IFS='|' read -r fact vars key <<<"$entry"
    value=""
    source=""
    if [ -n "${coyote_fact_flag[$fact]:-}" ]; then
      value="${coyote_fact_flag[$fact]}"
      source="--$fact"
    else
      for var in $vars; do
        if [ -n "${!var:-}" ]; then
          value="${!var}"
          source="$var"
          break
        fi
      done
    fi
    if [ -n "${looked[$key]:-}" ]; then
      if [ -z "$value" ]; then
        value="${looked[$key]}"
        source="$origin"
      elif [ "$value" != "${looked[$key]}" ]; then
        source="$source; $origin has ${looked[$key]}"
      fi
    fi
    coyote_fact_value[$fact]="$value"
    coyote_fact_source[$fact]="${source:-unset}"
    if [ -n "$value" ]; then
      export "${vars%% *}=$value"
    fi
  done

  case "${coyote_fact_value[rescan]}" in
    "" | endpoint | root-port) ;;
    *)
      echo "ERROR: unknown rescan method ${coyote_fact_value[rescan]} (endpoint or root-port)" >&2
      exit 1
      ;;
  esac
  if [ -n "${coyote_fact_value[hw-server-port]}" ] &&
    [[ ! "${coyote_fact_value[hw-server-port]}" =~ ^[0-9]+$ ]]; then
    echo "ERROR: invalid hw_server port: ${coyote_fact_value[hw-server-port]}" >&2
    exit 1
  fi

  # A tool run by another hardware tool does not repeat the report.
  if [ "${COYOTE_NIX_FACTS_REPORTED:-0}" != 1 ]; then
    {
      if [ -n "$board" ]; then
        echo "Board facts for $board on $host ($board_source):"
      else
        echo "Board facts (no --board; from flags and variables):"
      fi
      for entry in "${coyote_fact_table[@]}"; do
        fact="${entry%%|*}"
        printf '  %-16s %-28s %s\n' "$fact" "${coyote_fact_value[$fact]:-(unset)}" \
          "${coyote_fact_source[$fact]}"
      done
    } >&2
    export COYOTE_NIX_FACTS_REPORTED=1
  fi
}

# After a PCI rescan, Linux binds any loaded driver whose IDs match the
# rediscovered functions, so a rescan can hand our board, or another FPGA, to
# someone else's driver. The tools record the other FPGAs' bindings first and
# check both after every rescan and after insmod. They never unbind a driver.

# The other FPGAs: those in the board facts (other-fpgas) and every other
# function of an FPGA vendor outside the selected endpoint's slot.
coyote_other_fpgas() {
  local entry bdf path vendor slot="${FPGA_BDF%.*}"
  local -A seen=()
  for entry in ${coyote_fact_value[other-fpgas]:-${COYOTE_NIX_OTHER_FPGAS:-}}; do
    bdf="$(coyote_normalize_bdf "${entry%%=*}")" || return 1
    [ -z "${seen[$bdf]:-}" ] || continue
    seen[$bdf]=1
    printf '%s\n' "$bdf"
  done
  for path in /sys/bus/pci/devices/*; do
    [ -r "$path/vendor" ] || continue
    vendor="$(<"$path/vendor")"
    case "$vendor" in
      0x10ee | 0x1172) ;;
      *) continue ;;
    esac
    bdf="${path##*/}"
    [ "${bdf%.*}" != "$slot" ] || continue
    [ -z "${seen[$bdf]:-}" ] || continue
    seen[$bdf]=1
    printf '%s\n' "$bdf"
  done
}

# One "bdf binding" line per other FPGA; the binding is a driver, none or absent.
coyote_other_fpga_bindings() {
  local bdf owner
  while IFS= read -r bdf; do
    [ -n "$bdf" ] || continue
    if [ ! -e "/sys/bus/pci/devices/$bdf" ]; then
      owner=absent
    else
      owner="$(coyote_bound_driver "$bdf")"
    fi
    printf '%s %s\n' "$bdf" "${owner:-none}"
  done < <(coyote_other_fpgas)
}

coyote_other_fpgas_before=""
coyote_record_other_fpgas() {
  local entry bdf expected line
  coyote_other_fpgas_before="$(coyote_other_fpga_bindings)" || return 1
  if [ -z "$coyote_other_fpgas_before" ]; then
    echo "Other FPGAs on this host: none found." >&2
    return 0
  fi
  echo "Other FPGAs on this host, before:" >&2
  while IFS= read -r line; do
    echo "  $line" >&2
  done <<<"$coyote_other_fpgas_before"
  for entry in ${coyote_fact_value[other-fpgas]:-${COYOTE_NIX_OTHER_FPGAS:-}}; do
    [[ "$entry" == *=* ]] || continue
    bdf="$(coyote_normalize_bdf "${entry%%=*}")" || return 1
    expected="${entry#*=}"
    line="$(grep "^$bdf " <<<"$coyote_other_fpgas_before" || true)"
    if [ "${line#* }" != "$expected" ]; then
      echo "Note: $bdf is ${line#* }, but the board facts expect $expected." >&2
    fi
  done
}

# Fail if another FPGA's binding changed since coyote_record_other_fpgas.
coyote_check_other_fpgas() {
  local label="$1" now
  now="$(coyote_other_fpga_bindings)" || return 1
  if [ "$now" != "$coyote_other_fpgas_before" ]; then
    {
      echo "ERROR: other FPGAs' bindings changed after $label. Leaving them as they are."
      echo "  before:"
      echo "    ${coyote_other_fpgas_before//$'\n'/$'\n'    }"
      echo "  after:"
      echo "    ${now//$'\n'/$'\n'    }"
    } >&2
    return 1
  fi
  if [ -n "$now" ]; then
    echo "Other FPGAs after $label: unchanged." >&2
  fi
}

# After a rescan the endpoint must be unbound or bound to the Coyote driver
# being loaded ($2; any supported Coyote module if empty; none if "-").
coyote_post_rescan_check() {
  local label="$1" allowed="${2:-}" owner expected
  if [ ! -e "/sys/bus/pci/devices/$FPGA_BDF" ]; then
    echo "ERROR: endpoint $FPGA_BDF is absent after $label." >&2
    return 1
  fi
  owner="$(coyote_bound_driver "$FPGA_BDF")"
  case "$allowed" in
    "") expected="unbound or a Coyote driver" ;;
    -) expected="unbound" ;;
    *) expected="unbound or $allowed" ;;
  esac
  if [ -n "$owner" ] && { [ "$allowed" = - ] ||
    { [ -n "$allowed" ] && [ "$owner" != "$allowed" ]; } ||
    { [ -z "$allowed" ] && ! coyote_supported_module "$owner"; }; }; then
    echo "ERROR: after $label, $FPGA_BDF is bound to $owner, not $expected." \
      "Stopping without unbinding it." >&2
    return 1
  fi
  echo "Endpoint $FPGA_BDF after $label: ${owner:-unbound}." >&2
  coyote_check_other_fpgas "$label"
}

# Print a command that a dry run does not run.
coyote_would_run() {
  local text
  printf -v text '%q ' "$@"
  echo "would run: ${text% }"
}

# The PCIe port directly above the selected endpoint.
coyote_parent_port() {
  local path
  path="$(readlink -f "/sys/bus/pci/devices/$FPGA_BDF")" || return 1
  basename "$(dirname "$path")"
}

# fpga-nix's hot-reset arguments for the selected endpoint.
coyote_hot_reset_args() {
  if [ -n "${coyote_fact_value[rescan]:-${FPGA_NIX_HOT_RESET_RESCAN_METHOD:-}}" ]; then
    printf '%s\n' --rescan "${coyote_fact_value[rescan]:-$FPGA_NIX_HOT_RESET_RESCAN_METHOD}"
  fi
}

# FPGA claims through fpgahog's token-owned reservations.
coyote_fpgahog_binary() {
  command -v fpgahog || {
    echo "ERROR: claiming the FPGA needs fpgahog on PATH (deploy-hw: or pass --no-claim)." >&2
    return 1
  }
}

# Sets hog_binary and hog_command (sudo unless root).
coyote_fpgahog_setup() {
  hog_binary="$(coyote_fpgahog_binary)" || return 1
  if [ "$EUID" -eq 0 ]; then
    hog_command=("$hog_binary")
  else
    # Authenticate first: a cleanup must never wait for a password.
    sudo -v
    hog_command=(sudo -n "$hog_binary")
  fi
}

# Acquire an exclusive claim on FPGA_BDF with token $1 and expiry $2. Sets
# coyote_claim_state to created or reused and coyote_claim_receipt.
coyote_acquire_claim() {
  local token="$1" expiry="$2" receipt rc release_binary
  if receipt="$("${hog_command[@]}" reservation acquire --bdf "$FPGA_BDF" --token "$token" \
    --expiry "$expiry")"; then
    printf -v release_binary '%q' "$hog_binary"
    receipt="${receipt//sudo fpgahog/sudo $release_binary}"
    printf '%s\n' "$receipt"
  else
    rc=$?
    printf '%s\n' "$receipt" >&2
    return "$rc"
  fi
  # fpgahog reuses an exclusive claim the caller already holds. Its output may
  # start with maintenance messages, so look for the receipt line.
  # shellcheck disable=SC2034
  if grep -q '^Reusing reservation ' <<<"$receipt"; then
    coyote_claim_state=reused
  else
    coyote_claim_state=created
  fi
  # shellcheck disable=SC2034
  coyote_claim_receipt="$receipt"
}

# Release only the claim created with token $1.
coyote_release_claim() {
  if ! "${hog_command[@]}" reservation release --token "$1"; then
    echo "ERROR: releasing the claim failed. Recover with:" >&2
    printf '  sudo %q reservation release --token %q\n' "$hog_binary" "$1" >&2
    return 1
  fi
}
