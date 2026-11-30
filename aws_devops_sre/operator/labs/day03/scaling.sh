#!/usr/bin/env bash
# Day 3 helper: watch scaling, read scaling activity, switch on 20-second metrics (CLI only).
#
#   scaling.sh sample                one line now: UTC time, desired, running, pending, CPU % (latest 1-minute average)   (read-only)
#   scaling.sh watch LABEL [SECS]    one line every SECS (default 20) until Ctrl-C; also appended to labs/out/day03/LABEL.tsv   (read-only)
#   scaling.sh activity [N]          the last N Application Auto Scaling activities (default 10)                          (read-only)
#   scaling.sh highres on            turn on 20-second CPU and memory metrics for the service (starts a deployment)       (changes AWS, asks first)
#   scaling.sh highres check         show what the latest service revision says about monitoring                         (read-only)
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: scaling.sh sample | watch LABEL [SECS] | activity [N] | highres on | highres check
Only `highres on` changes AWS (it asks first). The 20-second step has no Terraform argument in provider 6.74.0.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -ge 1 ] || { usage >&2; exit 2; }
cmd=$1; shift

load_env
lab_clean_env
require_region
require_account A
OUT_DIR=$(lab_out_dir) || exit 1
cluster=$(tf_out service cluster_name) || exit 1
service=$(tf_out service service_name) || exit 1
rid=$(tf_out service scalable_resource_id) || exit 1
[ "$cluster" != null ] && [ "$service" != null ] || die "the service layer is not applied. Run ./up.sh day3 first."

minutes_ago() { # minutes_ago N : UTC time stamp, BSD date first, GNU date second
  date -u -v-"$1"M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$1 minutes ago" +%Y-%m-%dT%H:%M:%SZ
}

sample_line() {
  local d cpu t0 t1
  d=$(aws_a ecs describe-services --cluster "$cluster" --services "$service" --query 'services[0].[desiredCount,runningCount,pendingCount]' --output text) || return 1
  t0=$(minutes_ago 3); t1=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  cpu=$(aws_a cloudwatch get-metric-statistics --namespace AWS/ECS --metric-name CPUUtilization \
    --dimensions "Name=ClusterName,Value=$cluster" "Name=ServiceName,Value=$service" \
    --start-time "$t0" --end-time "$t1" --period 60 --statistics Average \
    --query 'sort_by(Datapoints,&Timestamp)[-1].Average' --output text) || return 1
  case "$cpu" in None|'') cpu=- ;; *) cpu=$(printf '%.0f' "$cpu") ;; esac
  printf '%s\t%s\t%s\n' "$(date -u +%H:%M:%S)" "$d" "$cpu"
}

case "$cmd" in
  sample)
    printf 'time_utc\tdesired\trunning\tpending\tcpu_pct\n'
    sample_line || exit 1 ;;
  watch)
    label=${1:-}
    [ -n "$label" ] || die "usage: scaling.sh watch LABEL [SECS]"
    case "$label" in *[!A-Za-z0-9_-]*) die "LABEL may use letters, digits, _ and - only" ;; esac
    secs=${2:-20}
    case "$secs" in ''|*[!0-9]*) die "SECS must be a number" ;; esac
    mkdir -p "$OUT_DIR/day03" || die "cannot create $OUT_DIR/day03"
    f=$OUT_DIR/day03/$label.tsv
    [ -s "$f" ] || printf 'time_utc\tdesired\trunning\tpending\tcpu_pct\n' > "$f"
    echo "Writing to $f. Ctrl-C to stop."
    printf 'time_utc\tdesired\trunning\tpending\tcpu_pct\n'
    while :; do
      line=$(sample_line) || exit 1
      printf '%s\n' "$line" | tee -a "$f"
      sleep "$secs"
    done ;;
  activity)
    n=${1:-10}
    case "$n" in ''|*[!0-9]*) die "N must be a number" ;; esac
    [ "$rid" != null ] || die "no scalable target yet (scaling_mode is none): apply with -var scaling_mode=cpu first."
    aws_a application-autoscaling describe-scaling-activities --service-namespace ecs --resource-id "$rid" \
      --max-results "$n" --include-not-scaled-activities --query 'ScalingActivities[].[StartTime,StatusCode,Description,Cause,NotScaledReasons[].Code]' --output text ;;
  highres)
    sub=${1:-}
    case "$sub" in
      on)
        confirm "Turn on 20-second CPU and memory metrics for $service in account $ACCOUNT_A_ID (starts a deployment)?" || die "not confirmed; nothing changed"
        if ! out=$(aws_a ecs update-service --cluster "$cluster" --service "$service" \
              --monitoring 'metricConfigurations=[{metricNames=[CPUUtilization,MemoryUtilization],resolutionSeconds=20}]' \
              --query 'service.[serviceName,desiredCount]' --output text 2>&1); then
          echo "$out" >&2
          die "the call failed. If the message says the option or a parameter is unknown, your AWS CLI is too old (the first version that knows --monitoring is a check). Update it, then rerun."
        fi
        echo "$out"
        ok "started. Wait for the deployment: ./day02/svc.sh wait   then: ./day03/scaling.sh highres check" ;;
      check)
        deps=$(aws_a ecs list-service-deployments --cluster "$cluster" --service "$service" --status SUCCESSFUL --output json) || exit 1
        dep=$(printf '%s' "$deps" | jq -r '[.serviceDeployments[]] | sort_by(.createdAt) | last | .targetServiceRevisionArn // empty') || exit 1
        [ -n "$dep" ] || die "no successful deployment yet; wait for it."
        out=$(aws_a ecs describe-service-revisions --service-revision-arns "$dep" --output json) || exit 1
        printf '%s' "$out" | jq '.serviceRevisions[0] | {monitoring: (.monitoring // "no monitoring field in this revision")}' ;;
      *) usage >&2; exit 2 ;;
    esac ;;
  *) usage >&2; exit 2 ;;
esac
