usage() {
  cat >&2 <<'EOF'
Usage: claim [--board <name> | --bdf <bdf>] [--expiry <never|4h|date>] [--dry-run]
       claim --release --token <uuid>
Claim an FPGA exclusively with fpgahog, for example for several deployments in a
row. deploy-hw reuses a claim you hold and leaves it alone. A new claim's token
is printed on stdout; release the claim with it. If you already hold the FPGA,
nothing new is claimed and nothing is printed on stdout.
EOF
  coyote_hw_options_help
}

expiry=never
release=0
token=""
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
    --expiry | --token)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        echo "ERROR: $1 requires a value" >&2
        exit 1
      fi
      if [ "$1" = --expiry ]; then expiry="$2"; else token="$2"; fi
      shift 2
      ;;
    --expiry=*)
      expiry="${1#--expiry=}"
      shift
      ;;
    --token=*)
      token="${1#--token=}"
      shift
      ;;
    --release)
      release=1
      shift
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage
      exit 1
      ;;
  esac
done

if [ "$release" = 1 ]; then
  if [ -z "$token" ]; then
    echo "ERROR: claim --release needs the claim's --token." >&2
    exit 1
  fi
  if [ "${coyote_dry_run:-0}" = 1 ]; then
    coyote_fpgahog_binary >/dev/null
    coyote_would_run sudo fpgahog reservation release --token "$token"
    exit 0
  fi
  coyote_fpgahog_setup
  coyote_release_claim "$token"
  exit 0
fi

if [ -n "$token" ]; then
  echo "ERROR: --token is only for --release; a new claim gets a new token." >&2
  exit 1
fi
if [ -z "$expiry" ]; then
  echo "ERROR: --expiry requires a value" >&2
  exit 1
fi

coyote_resolve_facts
if [ -z "${FPGA_BDF:-}" ]; then
  echo "ERROR: no endpoint BDF: pass --board <name> or --bdf <bdf>, or set FPGA_BDF." >&2
  exit 1
fi
FPGA_BDF="$(coyote_normalize_bdf "$FPGA_BDF")"

if [ "${coyote_dry_run:-0}" = 1 ]; then
  coyote_fpgahog_binary >/dev/null
  coyote_would_run sudo fpgahog reservation acquire --bdf "$FPGA_BDF" --token NEW-UUID \
    --expiry "$expiry"
  exit 0
fi

coyote_fpgahog_setup
token="$(uuidgen)"
set +e
coyote_acquire_claim "$token" "$expiry" >&2
rc=$?
set -e
if [ "$rc" -ne 0 ]; then
  # A failed acquisition may still have recorded the claim; the token releases only that.
  # hog_command is set by coyote_fpgahog_setup.
  # shellcheck disable=SC2154
  "${hog_command[@]}" reservation release --token "$token" >/dev/null 2>&1 || true
  exit "$rc"
fi
# Set by coyote_acquire_claim.
# shellcheck disable=SC2154
if [ "$coyote_claim_state" = reused ]; then
  echo "You already hold $FPGA_BDF; nothing new was claimed." >&2
  exit 0
fi
echo "Claimed $FPGA_BDF. Release it with: claim --release --token $token" >&2
printf '%s\n' "$token"
