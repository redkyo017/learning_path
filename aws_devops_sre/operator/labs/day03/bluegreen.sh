#!/usr/bin/env bash
# Day 3 helper for the native ECS blue/green deployment on the service layer's ALB.
#
#   bluegreen.sh status          rule weights, target health of both groups, deployments, deployment alarms   (read-only)
#   bluegreen.sh versions        what the production listener (80) and the test listener (9001) answer       (HTTP only)
#   bluegreen.sh poll [S] [N]    the same, every S seconds (default 2), N times (default 60), one line each       (HTTP only)
#   bluegreen.sh bad-traffic [M] send 15 requests a minute to /status/500 on the TEST listener for M minutes (default 5)
#   bluegreen.sh rollback        stop the running deployment with stop type ROLLBACK                         (changes AWS, asks first)
# The test listener exists only while deployment_strategy=BLUE_GREEN. It answers allow_cidrs only (your IP).
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: bluegreen.sh status | versions | poll [SECONDS] [COUNT] | bad-traffic [MINUTES] | rollback
Only rollback changes AWS (it asks first). Run from aws_devops_sre/operator/labs.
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
[ "$dns" != null ] || die "the service layer is not applied. Run ./up.sh day3 first."
cluster=$(tf_out service cluster_name) || exit 1
service=$(tf_out service service_name) || exit 1
rule=$(tf_out service prod_rule_arn) || exit 1
blue=$(tf_out service tg_blue_arn) || exit 1
green=$(tf_out service tg_green_arn) || exit 1
test_rule=$(tf_out service test_rule_arn) || exit 1

INFLIGHT="PENDING IN_PROGRESS STOP_REQUESTED ROLLBACK_REQUESTED ROLLBACK_IN_PROGRESS"

# inflight_json : the deployments in an in-flight state, as JSON. Dies when a read fails or when the answer has
# another page (a nextToken): a partial list must never read as "nothing running".
inflight_json() {
  local d
  # shellcheck disable=SC2086
  d=$(aws_a ecs list-service-deployments --cluster "$cluster" --service "$service" --status $INFLIGHT --output json) || die "could not list in-flight deployments"
  printf '%s' "$d" | jq -e '(.serviceDeployments | type) == "array" and ((.nextToken // null) == null)' >/dev/null \
    || die "the in-flight deployment list is unreadable or has another page (nextToken); refusing to guess."
  printf '%s' "$d"
}

case "$cmd" in
  status)
    # Every call is captured and checked first: a failed read must never print an empty "all fine" section.
    r=$(aws_a elbv2 describe-rules --rule-arns "$rule" --output json) || die "could not read the production rule"
    w=$(printf '%s' "$r" | jq -r --arg b "$blue" --arg g "$green" '.Rules[0].Actions[] | select(.Type == "forward") | .ForwardConfig.TargetGroups[] | "  \(if .TargetGroupArn == $b then "blue " elif .TargetGroupArn == $g then "green" else "other" end) weight \(.Weight)"') || die "could not parse the production rule"
    [ -n "$w" ] || die "the production rule has no forward weights"
    thb=$(aws_a elbv2 describe-target-health --target-group-arn "$blue" --output json) || die "could not read target health of blue"
    thg=$(aws_a elbv2 describe-target-health --target-group-arn "$green" --output json) || die "could not read target health of green"
    deps=$(aws_a ecs list-service-deployments --cluster "$cluster" --service "$service" --max-results 5 --output json) || die "could not list deployments"
    infl=$(inflight_json) || exit 1
    al=$(aws_a cloudwatch describe-alarms --alarm-names "$NAME_PREFIX-target-5xx" "$NAME_PREFIX-p95-latency" --output json) || die "could not read the deployment alarms"
    na=$(printf '%s' "$al" | jq -er '.MetricAlarms | length') || die "could not parse the alarms"
    [ "$na" = 2 ] || die "expected exactly 2 deployment alarms ($NAME_PREFIX-target-5xx and $NAME_PREFIX-p95-latency), found $na. Not safe to judge."
    echo "== production rule weights (what ECS has set)"
    printf '%s\n' "$w"
    for pair in "blue:$thb" "green:$thg"; do
      echo "== targets in ${pair%%:*}"
      t=$(printf '%s' "${pair#*:}" | jq -r '.TargetHealthDescriptions[] | "  \(.Target.Id) \(.TargetHealth.State) \(.TargetHealth.Reason // "")"') || die "could not parse target health"
      if [ -z "$t" ]; then echo "  (no registered targets)"; else printf '%s\n' "$t"; fi
    done
    echo "== newest deployments"
    printf '%s' "$deps" | jq -r '.serviceDeployments | sort_by(.createdAt) | reverse | .[:3][] | "  \(.status) \(.serviceDeploymentArn)"' || die "could not parse deployments"
    echo "== deployment alarms"
    printf '%s' "$al" | jq -r '.MetricAlarms[] | "  \(.AlarmName) \(.StateValue)"' || die "could not parse alarms"
    bad=$(printf '%s' "$al" | jq -r '[.MetricAlarms[] | select(.StateValue != "OK")] | length') || die "could not parse alarms"
    busy=$(printf '%s' "$infl" | jq -r '.serviceDeployments | length') || die "could not parse deployments"
    if [ "$bad" = 0 ] && [ "$busy" = 0 ]; then echo "SAFE TO DEPLOY: yes (both alarms OK, no deployment in flight)"; else echo "SAFE TO DEPLOY: no ($bad alarm(s) not OK, $busy deployment(s) in flight)"; fi ;;
  versions)
    command -v curl >/dev/null 2>&1 || die "curl not found"
    echo "production  http://$dns/"
    curl -sS --noproxy '*' --max-time 8 "http://$dns/" || echo "  (no answer)"
    echo
    if [ "$test_rule" = null ]; then echo "test listener: not present (deployment_strategy is ROLLING)"; else
      echo "test        http://$dns:9001/"
      curl -sS --noproxy '*' --max-time 8 "http://$dns:9001/" || echo "  (no answer: is MY_IP_CIDR your current address?)"
      echo
    fi ;;
  poll)
    command -v curl >/dev/null 2>&1 || die "curl not found"
    secs=${1:-2}; count=${2:-60}
    case "$secs$count" in ''|*[!0-9]*) die "usage: bluegreen.sh poll [SECONDS] [COUNT]" ;; esac
    [ "$secs" -ge 1 ] || die "SECONDS must be at least 1"
    echo "time_utc  production(80)  test(9001): the version each answers; Ctrl-C to stop"
    i=0
    while [ "$i" -lt "$count" ]; do
      p=$(curl -s --noproxy '*' --max-time 3 "http://$dns/" | jq -r '.version // "?"' 2>/dev/null) || p=-
      if [ "$test_rule" = null ]; then t=none; else t=$(curl -s --noproxy '*' --max-time 3 "http://$dns:9001/" | jq -r '.version // "?"' 2>/dev/null) || t=-; fi
      printf '%s  %s  %s\n' "$(date -u +%H:%M:%S)" "${p:--}" "${t:--}"
      i=$((i+1)); sleep "$secs"
    done ;;
  bad-traffic)
    mins=${1:-5}
    case "$mins" in ''|*[!0-9]*) die "MINUTES must be a number" ;; esac
    [ "$test_rule" != null ] || die "no test listener: apply with deployment_strategy=BLUE_GREEN first."
    m=0
    while [ "$m" -lt "$mins" ]; do
      i=0
      while [ "$i" -lt 15 ]; do
        curl -s -o /dev/null --noproxy '*' --max-time 5 "http://$dns:9001/status/500"
        i=$((i+1)); sleep 4
      done
      m=$((m+1)); echo "$(date -u +%H:%M:%S) minute $m of $mins sent"
    done ;;
  rollback)
    deps=$(inflight_json) || exit 1
    arns=$(printf '%s' "$deps" | jq -r '.serviceDeployments[].serviceDeploymentArn') || die "could not parse deployments"
    [ -n "$arns" ] || die "no deployment is running; nothing to roll back (after the bake time blue is gone, see the day file)."
    case "$arns" in *[[:space:]]*) die "more than one deployment in flight: $arns. Stop the one you mean by hand." ;; esac
    confirm "Stop deployment $arns with ROLLBACK in account $ACCOUNT_A_ID?" || die "not confirmed; nothing changed"
    aws_a ecs stop-service-deployment --service-deployment-arn "$arns" --stop-type ROLLBACK --query 'serviceDeploymentArn' --output text || exit 1
    ok "rollback requested at $(date -u +%H:%M:%S) UTC. Watch: ./day03/bluegreen.sh status" ;;
  *) usage >&2; exit 2 ;;
esac
