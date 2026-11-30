# Tests for labs/day03/{bluegreen,scaling}.sh (Task 12 fix round 1). Sourced by run.sh; sandbox with stubs.
D3=$LABS_DIR/day03

d3_setup() {
  write_env ENABLE_ACCOUNT_B=false
  export LAB_OUT_DIR="$SB/out"; mkdir -p "$LAB_OUT_DIR" "$SB/resp" "$SB/tfout"
  export STUB_RESP="$SB/resp" STUB_TF_OUT="$SB/tfout"
  cat > "$SB/tfout/service.json" <<'JSON'
{"alb_dns_name":{"value":"opslab-alb-123.ap-southeast-1.elb.amazonaws.com"},
 "cluster_name":{"value":"opslab"},"service_name":{"value":"opslab-app"},
 "prod_rule_arn":{"value":"arn:rule"},"test_rule_arn":{"value":"arn:testrule"},
 "scalable_resource_id":{"value":"service/opslab/opslab-app"},
 "tg_blue_arn":{"value":"arn:tg-blue"},"tg_green_arn":{"value":"arn:tg-green"}}
JSON
  echo '{"TargetHealthDescriptions":[{"Target":{"Id":"10.0.1.5"},"TargetHealth":{"State":"healthy"}}]}' > "$SB/resp/any.any.elbv2.describe-target-health"
  echo '{"serviceDeployments":[{"serviceDeploymentArn":"arn:sd/old","status":"SUCCESSFUL","createdAt":"2026-11-29T09:00:00+00:00","targetServiceRevisionArn":"arn:rev/old"},{"serviceDeploymentArn":"arn:sd/new","status":"SUCCESSFUL","createdAt":"2026-11-29T10:00:00+00:00","targetServiceRevisionArn":"arn:rev/new"}]}' > "$SB/resp/any.any.ecs.list-service-deployments"
  echo '{"MetricAlarms":[{"AlarmName":"opslab-target-5xx","StateValue":"OK"},{"AlarmName":"opslab-p95-latency","StateValue":"OK"}]}' > "$SB/resp/any.any.cloudwatch.describe-alarms"
  d3_status_aware_stub
}
# The shared stub ignores --status and --next-token. This wrapper makes `ecs list-service-deployments` honour them:
# the canned file is filtered by the statuses given, --max-results is applied after the filter, and STUB_DEPS_NEXT=1
# adds a nextToken to a first page. A canned file that starts with ERR: goes to the shared stub (so it fails there).
d3_status_aware_stub() {
  mv "$SB/bin/aws" "$SB/bin/aws.real"
  cat > "$SB/bin/aws" <<'WRAP'
#!/bin/bash
real=$(dirname "$0")/aws.real
case " $* " in
  *" ecs list-service-deployments "*)
    f=$STUB_RESP/any.any.ecs.list-service-deployments
    case "$(head -c4 "$f")" in ERR:) exec "$real" "$@" ;; esac
    echo "aws $*" >> "$STUB_LOG"; echo "ecs list-service-deployments" >> "$STUB_LOG.sv"
    statuses=; token=; mode=0; max=100
    while [ $# -gt 0 ]; do
      case "$1" in
        --status) mode=1 ;;
        --next-token) mode=2 ;;
        --max-results) max=$2; shift; mode=0 ;;
        --*) mode=0; [ "$1" = --output ] || [ "$1" = --cluster ] || [ "$1" = --service ] || [ "$1" = --profile ] || [ "$1" = --region ] || [ "$1" = --query ] && shift ;;
        *) [ $mode = 1 ] && statuses="$statuses $1"; [ $mode = 2 ] && { token=$1; mode=0; } ;;
      esac
      shift
    done
    jq -c --arg st "$statuses" --argjson max "$max" --arg next "${STUB_DEPS_NEXT:-}" --arg tok "$token" '
      ($st | split(" ") | map(select(length > 0))) as $s
      | {serviceDeployments: ([.serviceDeployments[] | select(($s | length) == 0 or (.status as $x | $s | index($x)))] | .[:$max])}
      | if $next == "1" and $tok == "" then . + {nextToken: "T1"} else . end' "$f"
    exit 0 ;;
esac
exec "$real" "$@"
WRAP
  chmod +x "$SB/bin/aws"
}
d3() { out=$(/bin/bash "$@" 2>&1 < /dev/null) && rc=0 || rc=$?; }

test_bg_status_happy_path() {
  d3_setup; d3 "$D3/bluegreen.sh" status
  assert_status "$rc" 0 "$out"; assert_contains "$out" "opslab-target-5xx"; assert_contains "$out" "opslab-p95-latency"
  assert_contains "$out" "SAFE TO DEPLOY: yes"
}
test_bg_status_fails_closed_on_alarm_error() {
  d3_setup; echo 'ERR:An error occurred (AccessDenied) when calling the DescribeAlarms operation' > "$SB/resp/any.any.cloudwatch.describe-alarms"
  d3 "$D3/bluegreen.sh" status
  assert_nonzero "$rc"; assert_not_contains "$out" "SAFE TO DEPLOY: yes"
}
test_bg_status_fails_closed_on_deployment_list_error() {
  d3_setup; echo 'ERR:Throttling' > "$SB/resp/any.any.ecs.list-service-deployments"
  d3 "$D3/bluegreen.sh" status
  assert_nonzero "$rc"; assert_not_contains "$out" "SAFE TO DEPLOY: yes"
}
test_bg_status_fails_when_an_alarm_is_missing() {
  d3_setup; echo '{"MetricAlarms":[{"AlarmName":"opslab-target-5xx","StateValue":"OK"}]}' > "$SB/resp/any.any.cloudwatch.describe-alarms"
  d3 "$D3/bluegreen.sh" status
  assert_nonzero "$rc"; assert_not_contains "$out" "SAFE TO DEPLOY: yes"
}
test_bg_status_says_not_safe_when_an_alarm_fires() {
  d3_setup; echo '{"MetricAlarms":[{"AlarmName":"opslab-target-5xx","StateValue":"ALARM"},{"AlarmName":"opslab-p95-latency","StateValue":"OK"}]}' > "$SB/resp/any.any.cloudwatch.describe-alarms"
  d3 "$D3/bluegreen.sh" status
  assert_contains "$out" "SAFE TO DEPLOY: no"
}
test_bg_rollback_without_deployment_refuses() {
  d3_setup; echo '{"serviceDeployments":[]}' > "$SB/resp/any.any.ecs.list-service-deployments"
  out=$(printf 'y\n' | /bin/bash "$D3/bluegreen.sh" rollback 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "stop-service-deployment"
}
test_bg_rollback_stops_the_one_in_flight() {
  d3_setup; echo '{"serviceDeployments":[{"serviceDeploymentArn":"arn:sd/live","status":"IN_PROGRESS","createdAt":"2026-11-29T10:00:00+00:00"}]}' > "$SB/resp/any.any.ecs.list-service-deployments"
  out=$(printf 'y\n' | /bin/bash "$D3/bluegreen.sh" rollback 2>&1) && rc=0 || rc=$?
  assert_status "$rc" 0 "$out"; assert_contains "$(cat "$STUB_LOG")" "stop-service-deployment"
  assert_contains "$(cat "$STUB_LOG")" "--stop-type ROLLBACK"; assert_contains "$(cat "$STUB_LOG")" "arn:sd/live"
}
test_bg_rollback_refuses_two_in_flight() {
  d3_setup; echo '{"serviceDeployments":[{"serviceDeploymentArn":"arn:sd/a","status":"IN_PROGRESS","createdAt":"2026-11-29T10:00:00+00:00"},{"serviceDeploymentArn":"arn:sd/b","status":"PENDING","createdAt":"2026-11-29T10:01:00+00:00"}]}' > "$SB/resp/any.any.ecs.list-service-deployments"
  out=$(printf 'y\n' | /bin/bash "$D3/bluegreen.sh" rollback 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "stop-service-deployment"
}
test_bg_wrong_account_refuses_before_changes() {
  d3_setup; export STUB_ACCOUNT=999999999999
  out=$(printf 'y\n' | /bin/bash "$D3/bluegreen.sh" rollback 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "stop-service-deployment"
}
test_highres_check_uses_newest_successful_deployment() {
  d3_setup
  echo '{"serviceRevisions":[{"monitoring":{"metricConfigurations":[{"resolutionSeconds":20}]}}]}' > "$SB/resp/any.any.ecs.describe-service-revisions"
  d3 "$D3/scaling.sh" highres check
  assert_status "$rc" 0 "$out"; assert_contains "$(cat "$STUB_LOG")" "arn:rev/new"
  assert_not_contains "$(cat "$STUB_LOG")" "arn:rev/old"
}
test_highres_on_asks_before_changing() {
  d3_setup
  out=$(printf 'n\n' | /bin/bash "$D3/scaling.sh" highres on 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "update-service"
}

test_bg_status_in_flight_found_beyond_the_newest_five() {
  d3_setup
  echo '{"serviceDeployments":[{"serviceDeploymentArn":"a1","status":"SUCCESSFUL","createdAt":"2026-11-29T10:05:00+00:00"},{"serviceDeploymentArn":"a2","status":"SUCCESSFUL","createdAt":"2026-11-29T10:04:00+00:00"},{"serviceDeploymentArn":"a3","status":"SUCCESSFUL","createdAt":"2026-11-29T10:03:00+00:00"},{"serviceDeploymentArn":"a4","status":"SUCCESSFUL","createdAt":"2026-11-29T10:02:00+00:00"},{"serviceDeploymentArn":"a5","status":"SUCCESSFUL","createdAt":"2026-11-29T10:01:00+00:00"},{"serviceDeploymentArn":"live","status":"IN_PROGRESS","createdAt":"2026-11-29T10:00:00+00:00"}]}' > "$SB/resp/any.any.ecs.list-service-deployments"
  d3 "$D3/bluegreen.sh" status
  assert_contains "$out" "SAFE TO DEPLOY: no"
}
test_bg_status_dies_on_next_token() {
  d3_setup; export STUB_DEPS_NEXT=1
  d3 "$D3/bluegreen.sh" status
  assert_nonzero "$rc"; assert_not_contains "$out" "SAFE TO DEPLOY: yes"
}
test_bg_rollback_dies_on_next_token() {
  d3_setup; export STUB_DEPS_NEXT=1
  echo '{"serviceDeployments":[{"serviceDeploymentArn":"arn:sd/live","status":"IN_PROGRESS","createdAt":"2026-11-29T10:00:00+00:00"}]}' > "$SB/resp/any.any.ecs.list-service-deployments"
  out=$(printf 'y\n' | /bin/bash "$D3/bluegreen.sh" rollback 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "stop-service-deployment"
}
test_bg_poll_prints_one_line_per_poll_and_checks_arguments() {
  d3_setup
  d3 "$D3/bluegreen.sh" poll 1 2
  assert_status "$rc" 0 "$out"
  [ "$(printf '%s\n' "$out" | /usr/bin/grep -cE '^[0-9]{2}:[0-9]{2}:[0-9]{2} ')" = 2 ] || fail "expected 2 poll lines: $out"
  d3 "$D3/bluegreen.sh" poll x 2; assert_nonzero "$rc"
  d3 "$D3/bluegreen.sh" poll 0 2; assert_nonzero "$rc"
}
test_scaling_activity_asks_for_not_scaled_reasons() {
  d3_setup; d3 "$D3/scaling.sh" activity 5
  assert_status "$rc" 0 "$out"; assert_contains "$(cat "$STUB_LOG")" "NotScaledReasons"
  assert_contains "$(cat "$STUB_LOG")" "--include-not-scaled-activities"
}
