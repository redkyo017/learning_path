#!/usr/bin/env bash
# Run one load script from labs/load against the stack's ALB with k6 in Docker (nothing to install but Docker).
#
#   k6.sh deploy|ramp|spike [NAME=value ...]     only the names below, strictly checked
#     RATE (1-200) DURATION (90s ... 20m) SLOW_MS (0-120000)      deploy.js
#     PEAK (1-100) BURN_MS (1-5000) KIND (burn|slow)               ramp.js, spike.js
# The target is ALWAYS the ALB from the service layer's output; TARGET cannot be passed.
# Output is shown and copied to labs/out/k6-<script>-<UTC time>.txt. The exit status is k6's:
# 99 means a threshold failed (for deploy.js: at least one request did not get a 200).
# Needs Docker running. Image: grafana/k6:1.8.3 (pinned; K6_IMAGE may name another grafana/k6:X.Y.Z).
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: k6.sh deploy|ramp|spike [NAME=value ...]
  deploy  RATE=20 DURATION=4m SLOW_MS=0       steady load for a rolling deploy
  ramp    PEAK=8 BURN_MS=300 KIND=burn        12-minute ramp for scaling comparisons (KIND=slow: sleeping requests)
  spike   PEAK=8 BURN_MS=300 KIND=burn        sudden jump, 3 minutes high
Target is the ALB of the service layer (read from Terraform outputs); it cannot be overridden.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -ge 1 ] || { usage >&2; exit 2; }
script=$1; shift
case "$script" in deploy|ramp|spike) ;; *) usage >&2; die "unknown script '$script'" ;; esac
file=$HERE/../load/$script.js
[ -f "$file" ] || die "$file not found"

# --- validate every argument BEFORE any call. Whole strings are matched with [[ =~ ]] (a newline inside a value
# cannot hide behind a line-based match), numbers have no leading zeros (a leading 0 is octal in shell arithmetic),
# and arithmetic runs only on values that already passed. Anything that does not match stops the script here. ---
RE_KEY='^[A-Z_]{1,12}$'
RE_POS='^[1-9][0-9]{0,5}$'          # 1 .. 999999
RE_ZERO_OR_POS='^(0|[1-9][0-9]{0,5})$'
RE_DUR='^[1-9][0-9]{0,3}[sm]$'
RE_IMAGE='^grafana/k6:[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$'
pos_in() { # pos_in NAME VALUE MIN MAX
  [[ $2 =~ $RE_POS ]] || die "$1 must be a whole number without leading zeros (got '$2')"
  [ "$2" -ge "$3" ] && [ "$2" -le "$4" ] || die "$1 must be between $3 and $4 (got $2)"
}
envargs=()
seen=" "
for kv in "$@"; do
  [[ $kv =~ ^[A-Z_]{1,12}=.*$ ]] && [[ $kv != *$'\n'* ]] || die "argument '$kv' is not NAME=value on one line"
  k=${kv%%=*}; v=${kv#*=}
  [[ $k =~ $RE_KEY ]] || die "bad setting name '$k'"
  case "$seen" in *" $k "*) die "$k given twice" ;; esac
  seen="$seen$k "
  case "$k" in
    RATE) pos_in RATE "$v" 1 200 ;;
    PEAK) pos_in PEAK "$v" 1 100 ;;
    BURN_MS) pos_in BURN_MS "$v" 1 5000 ;;
    SLOW_MS)
      [[ $v =~ $RE_ZERO_OR_POS ]] || die "SLOW_MS must be 0 or a whole number without leading zeros (got '$v')"
      [ "$v" -le 120000 ] || die "SLOW_MS must be between 0 and 120000 (got $v)" ;;
    DURATION)
      [[ $v =~ $RE_DUR ]] || die "DURATION must look like 90s or 5m, no leading zero (got '$v')"
      n=${v%?}; u=${v#"$n"}
      if [ "$u" = m ]; then secs=$((n * 60)); else secs=$n; fi
      [ "$secs" -ge 1 ] && [ "$secs" -le 1200 ] || die "DURATION must be between 1 second and 20 minutes (got $v)" ;;
    KIND) [[ $v == burn || $v == slow ]] || die "KIND must be burn or slow" ;;
    *) die "'$k' is not an accepted setting (RATE, DURATION, SLOW_MS, PEAK, BURN_MS, KIND)" ;;
  esac
  envargs+=(-e "$k=$v")
done
image=${K6_IMAGE:-grafana/k6:1.8.3}
[[ $image =~ $RE_IMAGE ]] || die "K6_IMAGE must look exactly like grafana/k6:1.8.3 (one line, no spaces)"

load_env
lab_clean_env
require_region
require_account A
command -v docker >/dev/null 2>&1 || die "docker not found. Install Docker Desktop and start it."
docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop and retry."
dns=$(tf_out service alb_dns_name) || exit 1
[ "$dns" != null ] || die "the service layer is not applied. Run ./up.sh day2 first."
case "$dns" in
  *[!A-Za-z0-9.-]*|'') die "the ALB name '$dns' is not a plain host name; refusing" ;;
  *.elb.amazonaws.com) ;;
  *) die "the ALB name '$dns' does not end in .elb.amazonaws.com; refusing to send load anywhere else" ;;
esac
OUT_DIR=$(lab_out_dir) || exit 1

envargs=(-e "TARGET=http://$dns" ${envargs[@]+"${envargs[@]}"})
log=$OUT_DIR/k6-$script-$(date -u +%Y%m%dT%H%M%SZ).txt
echo "k6 $script against http://$dns  (image $image, log: $log)"
docker run --rm -i "$image" run "${envargs[@]}" - < "$file" 2>&1 | tee "$log"
exit "${PIPESTATUS[0]}"
