#!/usr/bin/env bash
# Day 2 helper for the service layer's ECS service and target groups.
#
#   svc.sh url                 print the ALB URL (only the account check calls AWS)
#   svc.sh status              service counts, deployments, target health, last events (read-only)
#   svc.sh events [N]          last N service events (default 10, read-only)
#   svc.sh count N             set the desired count, 0 to 6 (changes AWS, asks first)
#   svc.sh redeploy            start a new deployment of the same task definition (changes AWS, asks first)
#   svc.sh wait [MINUTES]      poll until the primary deployment is COMPLETED and running = desired (read-only)
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: svc.sh url | status | events [N] | count N (0-6) | redeploy | wait [MINUTES]
Works on the service layer's app service (cluster and service names come from its Terraform outputs).
count and redeploy change AWS and ask first; everything else only reads.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -ge 1 ] || { usage >&2; exit 2; }
cmd=$1; shift

load_env
lab_clean_env
require_region
require_account A

dns=$(tf_out service alb_dns_name) || exit 1
[ "$dns" != null ] || die "the service layer is not applied (no alb_dns_name). Run ./up.sh day2 first."
cluster=$(tf_out service cluster_name) || exit 1
service=$(tf_out service service_name) || exit 1
tg_blue=$(tf_out service tg_blue_arn) || exit 1
tg_green=$(tf_out service tg_green_arn) || exit 1
[ "$cluster" != null ] && [ "$service" != null ] || die "the service layer has no ECS service outputs; run ./up.sh day2."

case "$cmd" in
  url) echo "http://$dns" ;;
  status)
    out=$(aws_a ecs describe-services --cluster "$cluster" --services "$service" --output json) || exit 1
    echo "== service $service"
    printf '%s' "$out" | jq -r '.services[0] | "desired=\(.desiredCount) running=\(.runningCount) pending=\(.pendingCount) status=\(.status)"'
    printf '%s' "$out" | jq -r '.services[0].deployments[] | "  deployment \(.status) rollout=\(.rolloutState // "-") desired=\(.desiredCount) running=\(.runningCount) failed=\(.failedTasks) \(.taskDefinition | split("/") | last)"'
    for tg in "$tg_blue" "$tg_green"; do
      echo "== targets in ${tg##*/}"
      th=$(aws_a elbv2 describe-target-health --target-group-arn "$tg" --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State,TargetHealth.Reason]' --output text) || exit 1
      if [ -z "$th" ] || [ "$th" = None ]; then echo "  (no registered targets)"; else printf '%s\n' "$th" | sed 's/^/  /'; fi
    done
    echo "== last events"
    printf '%s' "$out" | jq -r '.services[0].events[:5][] | "  \(.createdAt) \(.message)"' ;;
  events)
    n=${1:-10}
    case "$n" in ''|*[!0-9]*) die "N must be a number" ;; esac
    out=$(aws_a ecs describe-services --cluster "$cluster" --services "$service" --output json) || exit 1
    printf '%s' "$out" | jq -r --argjson n "$n" '.services[0].events[:$n][] | "\(.createdAt) \(.message)"' ;;
  count)
    n=${1:-}
    case "$n" in ''|*[!0-9]*) die "usage: svc.sh count N (0 to 6)" ;; esac
    [ "${#n}" -le 2 ] && [ "$n" -le 6 ] || die "count is capped at 6 (the layer's max_capacity); refusing $n"
    confirm "Set desired count of $service to $n in account $ACCOUNT_A_ID?" || die "not confirmed; nothing changed"
    aws_a ecs update-service --cluster "$cluster" --service "$service" --desired-count "$n" --query 'service.[serviceName,desiredCount]' --output text || exit 1
    ok "desired count set to $n. Run ./day02/svc.sh wait, then ./day02/svc.sh status" ;;
  redeploy)
    confirm "Start a new deployment of $service (same task definition) in account $ACCOUNT_A_ID?" || die "not confirmed; nothing changed"
    aws_a ecs update-service --cluster "$cluster" --service "$service" --force-new-deployment --query 'service.[serviceName,desiredCount]' --output text || exit 1
    ok "deployment started at $(date -u +%H:%M:%S) UTC" ;;
  wait)
    mins=${1:-15}
    case "$mins" in ''|*[!0-9]*) die "MINUTES must be a number" ;; esac
    deadline=$(( $(date +%s) + mins * 60 ))
    while :; do
      out=$(aws_a ecs describe-services --cluster "$cluster" --services "$service" --output json) || exit 1
      line=$(printf '%s' "$out" | jq -r '.services[0] | [ (.deployments | length), (.desiredCount), (.runningCount), (.deployments[0].rolloutState // "-") ] | @tsv') || exit 1
      info=$(printf '%s' "$out" | jq -r '.services[0].deployments[0] | "task definition \((.taskDefinition // "-") | split("/") | last), failed tasks \(.failedTasks // 0), reason: \(.rolloutStateReason // "-")"') || exit 1
      echo "$(date -u +%H:%M:%S) deployments/desired/running/rollout: $line"
      echo "           $info"
      nd=$(printf '%s' "$line" | cut -f1); d=$(printf '%s' "$line" | cut -f2); r=$(printf '%s' "$line" | cut -f3); s=$(printf '%s' "$line" | cut -f4)
      if [ "$nd" = 1 ] && [ "$d" = "$r" ] && [ "$s" = COMPLETED ]; then ok "steady: $r task(s) running. $info. Read the reason: a rollback also ends steady."; exit 0; fi
      [ "$(date +%s)" -lt "$deadline" ] || die "not steady after $mins minutes; run ./day02/svc.sh status and ./day02/svc.sh events"
      sleep 15
    done ;;
  *) usage >&2; exit 2 ;;
esac
