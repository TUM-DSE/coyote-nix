# fpga-nix's hot-reset with Coyote's board facts: the endpoint and the rescan
# method can come from --board. fpga_nix_hot_reset is fpga-nix's tool.
usage() {
  echo "Usage: hot-reset [--board <name> | --bdf <bdf>] [--rescan endpoint|root-port] [--no-root-port-retry] [bdf]" >&2
  echo "PCIe hot reset of the FPGA's upstream port, then rediscovery (fpga-nix hot-reset)." >&2
  coyote_hw_options_help
}

passthrough=()
while [ $# -gt 0 ]; do
  if coyote_hw_option "$@"; then
    shift "${coyote_hw_shift:?}"
    continue
  fi
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --no-root-port-retry)
      passthrough+=("$1")
      shift
      ;;
    -*)
      echo "ERROR: unknown option: $1" >&2
      usage
      exit 1
      ;;
    *)
      if [ -n "${coyote_fact_flag[bdf]:-}" ]; then
        usage
        exit 1
      fi
      coyote_fact_flag[bdf]="$1"
      shift
      ;;
  esac
done

coyote_resolve_facts
coyote_endpoint_preflight
coyote_record_other_fpgas

mapfile -t reset_args < <(coyote_hot_reset_args)
reset_args+=("${passthrough[@]}" "$FPGA_BDF")

if [ "${coyote_dry_run:-0}" = 1 ]; then
  # fpga-nix refuses a reset domain with a bound function.
  owner="$(coyote_bound_driver "$FPGA_BDF")"
  if [ -n "$owner" ]; then
    echo "ERROR: $FPGA_BDF is bound to $owner; hot-reset needs it unbound." >&2
    exit 1
  fi
  echo "Dry run: secondary-bus reset of port $(coyote_parent_port), then rescan."
  coyote_would_run "${fpga_nix_hot_reset:?}" "${reset_args[@]}"
  echo "fpga-nix hot-reset has no dry run, so its own reset-domain checks run only in a real run."
  exit 0
fi

"${fpga_nix_hot_reset:?}" "${reset_args[@]}"
coyote_post_rescan_check "hot reset"
