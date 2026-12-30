usage() {
  cat >&2 <<'EOF'
Usage: claim [--board <name> | --bdf <bdf>] [--expiry <never|4h|date>] [--dry-run]
       claim release --token <uuid>        (or claim --release --token <uuid>)
       claim status [--board <name> | --bdf <bdf>]
Claim an FPGA exclusively with fpgahog, for example for several deployments in a
row. deploy-hw reuses a claim you hold and leaves it alone. A new claim's token
is printed on stdout as one line; release the claim with it. If you already hold
the FPGA, nothing new is claimed and nothing is printed on stdout.
`claim release` releases only the claim created with that token. `claim status`
prints alias=, bdf=, holder= (a user, or free) and token= (empty for a claim
without one) lines, one holder/token pair per claim.
EOF
  coyote_hw_options_help
}

expiry=never
release=0
status=0
token=""
case "${1:-}" in
  release)
    release=1
    shift
    ;;
  status)
    status=1
    shift
    ;;
esac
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

if [ "$status" = 1 ]; then
  # Facts go to stderr; stdout is only the status.
  coyote_resolve_facts
  if [ -z "${FPGA_BDF:-}" ]; then
    echo "ERROR: no endpoint BDF: pass --board <name> or --bdf <bdf>, or set FPGA_BDF." >&2
    exit 1
  fi
  FPGA_BDF="$(coyote_normalize_bdf "$FPGA_BDF")"
  hog_binary="$(coyote_fpgahog_binary)"
  # fpgahog status needs no root. Its tables separate columns by two or more spaces.
  report="$("$hog_binary" status)"
  alias="$(awk -v bdf="$FPGA_BDF" -F ' {2,}' '/^FPGAs:/ {t = 1; next}
    t && $2 == bdf {print $1; exit}' <<<"$report")"
  if [ -z "$alias" ]; then
    echo "ERROR: fpgahog has no FPGA at $FPGA_BDF." >&2
    exit 1
  fi
  echo "alias=$alias"
  echo "bdf=$FPGA_BDF"
  holders="$(awk -v alias="$alias" -F ' {2,}' '/^Active claims:/ {t = 1; getline; next}
    t && NF >= 3 {
      n = split($3, resources, ",")
      for (i = 1; i <= n; i++) if (resources[i] == alias || resources[i] == "host") {
        token = ""
        if (match($4, /deploy-hw reservation [0-9a-f-]+/))
          token = substr($4, RSTART + 22, RLENGTH - 22)
        print "holder=" $2; print "token=" token; break
      }
    }' <<<"$report")"
  if [ -n "$holders" ]; then
    printf '%s\n' "$holders"
  else
    echo "holder=free"
    echo "token="
  fi
  exit 0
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
