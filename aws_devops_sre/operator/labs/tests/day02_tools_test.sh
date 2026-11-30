# Tests for labs/day02/{svc,alb-log,k6}.sh (Task 12 fix round 1). Sourced by run.sh; each test runs in a sandbox
# with the stub aws, terraform and docker. No real AWS, no network.
D2=$LABS_DIR/day02

d2_setup() {
  write_env ENABLE_ACCOUNT_B=false
  export LAB_OUT_DIR="$SB/out"; mkdir -p "$LAB_OUT_DIR" "$SB/resp" "$SB/tfout"
  export STUB_RESP="$SB/resp" STUB_TF_OUT="$SB/tfout"
  cat > "$SB/tfout/service.json" <<'JSON'
{"alb_dns_name":{"value":"opslab-alb-123.ap-southeast-1.elb.amazonaws.com"},
 "cluster_name":{"value":"opslab"},"service_name":{"value":"opslab-app"},
 "tg_blue_arn":{"value":"arn:aws:elasticloadbalancing:ap-southeast-1:444444444444:targetgroup/opslab-blue/1"},
 "tg_green_arn":{"value":"arn:aws:elasticloadbalancing:ap-southeast-1:444444444444:targetgroup/opslab-green/2"},
 "alb_logs_bucket":{"value":"opslab-alb-logs-x"}}
JSON
}
d2() { out=$(/bin/bash "$@" 2>&1 < /dev/null) && rc=0 || rc=$?; }
sts_calls() { local n; n=$(/usr/bin/grep -c '^sts ' "$STUB_LOG.sv" 2>/dev/null); echo "${n:-0}"; }
docker_run_calls() { local n; n=$(/usr/bin/grep -c '^docker run' "$STUB_LOG.docker" 2>/dev/null); echo "${n:-0}"; }

test_k6_refuses_target_override() {
  d2_setup
  d2 "$D2/k6.sh" deploy TARGET=http://work.example.com
  assert_nonzero "$rc"; [ "$(docker_run_calls)" = 0 ] || fail "docker run happened: $(cat "$STUB_LOG.docker")"
}
test_k6_refuses_unknown_key_and_bad_values() {
  d2_setup
  d2 "$D2/k6.sh" deploy EVIL=1;          assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy RATE=abc;        assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy RATE=100000;     assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy DURATION=forever; assert_nonzero "$rc"
  d2 "$D2/k6.sh" ramp KIND=../etc;       assert_nonzero "$rc"
  d2 "$D2/k6.sh" ramp BURN_MS=99999;     assert_nonzero "$rc"
  [ "$(docker_run_calls)" = 0 ] || fail "docker run happened"
}
test_k6_checks_account_first() {
  d2_setup; export STUB_ACCOUNT=999999999999
  d2 "$D2/k6.sh" deploy RATE=5
  assert_nonzero "$rc"; assert_contains "$out" "999999999999"
  [ "$(docker_run_calls)" = 0 ] || fail "docker run on the wrong account"
}
test_k6_pinned_image_and_stack_target_only() {
  d2_setup
  d2 "$D2/k6.sh" deploy RATE=5 DURATION=2m
  assert_status "$rc" 0 "$out"
  run=$(/usr/bin/grep '^docker run' "$STUB_LOG.docker")
  assert_contains "$run" "grafana/k6:1.8.3"
  assert_contains "$run" "TARGET=http://opslab-alb-123.ap-southeast-1.elb.amazonaws.com"
  assert_contains "$run" "RATE=5"
  [ "$(printf '%s' "$run" | /usr/bin/grep -o 'TARGET=' | wc -l | tr -d ' ')" = 1 ] || fail "TARGET passed more than once: $run"
}
test_k6_refuses_foreign_dns_from_output() {
  d2_setup
  sed -i.bak 's/opslab-alb-123.ap-southeast-1.elb.amazonaws.com/evil.example.com/' "$SB/tfout/service.json"
  d2 "$D2/k6.sh" deploy RATE=5
  assert_nonzero "$rc"; [ "$(docker_run_calls)" = 0 ] || fail "docker run happened"
}
test_svc_count_is_capped() {
  d2_setup
  out=$(printf 'y\n' | /bin/bash "$D2/svc.sh" count 7 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "update-service"
  out=$(printf 'y\n' | /bin/bash "$D2/svc.sh" count 500 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "update-service"
  out=$(printf 'y\n' | /bin/bash "$D2/svc.sh" count 3 2>&1) && rc=0 || rc=$?
  assert_status "$rc" 0 "$out"; assert_contains "$(cat "$STUB_LOG")" "--desired-count 3"
}
test_svc_wait_names_the_task_definition() {
  d2_setup
  cat > "$SB/resp/any.any.ecs.describe-services" <<'JSON'
{"services":[{"desiredCount":2,"runningCount":2,"pendingCount":0,"status":"ACTIVE","events":[],
 "deployments":[{"status":"PRIMARY","rolloutState":"COMPLETED","rolloutStateReason":"ECS deployment ecs-svc/1 completed.","desiredCount":2,"runningCount":2,"failedTasks":0,"taskDefinition":"arn:aws:ecs:ap-southeast-1:444444444444:task-definition/opslab-app:7"}]}]}
JSON
  d2 "$D2/svc.sh" wait 1
  assert_status "$rc" 0 "$out"; assert_contains "$out" "opslab-app:7"; assert_contains "$out" "completed"
}
test_svc_wait_does_not_call_a_rollback_steady_without_saying_so() {
  d2_setup
  cat > "$SB/resp/any.any.ecs.describe-services" <<'JSON'
{"services":[{"desiredCount":2,"runningCount":2,"pendingCount":0,"status":"ACTIVE","events":[],
 "deployments":[{"status":"PRIMARY","rolloutState":"COMPLETED","rolloutStateReason":"ECS deployment circuit breaker: rolled back to the last completed deployment","desiredCount":2,"runningCount":2,"failedTasks":3,"taskDefinition":"arn:aws:ecs:ap-southeast-1:444444444444:task-definition/opslab-app:5"}]}]}
JSON
  d2 "$D2/svc.sh" wait 1
  assert_contains "$out" "rolled back"; assert_contains "$out" "opslab-app:5"
}
test_alb_log_local_commands_check_account() {
  d2_setup; export STUB_ACCOUNT=999999999999
  mkdir -p "$LAB_OUT_DIR/alb-logs/x"; printf 'x' | gzip > "$LAB_OUT_DIR/alb-logs/x/a.log.gz"
  d2 "$D2/alb-log.sh" show; assert_nonzero "$rc"; assert_contains "$out" "999999999999"
  d2 "$D2/alb-log.sh" count; assert_nonzero "$rc"; assert_contains "$out" "999999999999"
}
test_alb_log_show_parses_positions() {
  d2_setup
  mkdir -p "$LAB_OUT_DIR/alb-logs/x"
  printf '%s\n' 'http 2026-11-29T10:00:00.1Z app/opslab-alb/abc 203.0.113.7:5555 - -1 -1 -1 503 - 100 200 "GET http://x:80/ HTTP/1.1" "curl/8" - - arn:tg "Root=1-a" "-" "-" 0 2026-11-29T10:00:00.1Z "forward" "-" "-" "-" "-" "-" "-" TID "-" "-" "-" - - -' | gzip > "$LAB_OUT_DIR/alb-logs/x/a.log.gz"
  d2 "$D2/alb-log.sh" show '^50[234]$'
  assert_status "$rc" 0 "$out"; assert_contains "$out" "503"; assert_contains "$out" "GET http://x:80/ HTTP/1.1"
  d2 "$D2/alb-log.sh" count
  assert_contains "$out" "503"
}

test_k6_duration_is_capped() {
  d2_setup
  d2 "$D2/k6.sh" deploy DURATION=21m;   assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy DURATION=1201s; assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy DURATION=0m;    assert_nonzero "$rc"
  [ "$(docker_run_calls)" = 0 ] || fail "docker run happened for a refused duration"
  d2 "$D2/k6.sh" deploy DURATION=20m;   assert_status "$rc" 0 "$out"
  d2 "$D2/k6.sh" deploy DURATION=1200s; assert_status "$rc" 0 "$out"
}
test_k6_image_must_be_exactly_grafana_k6_x_y_z() {
  d2_setup
  K6_IMAGE='grafana/k6:1.8.3 -v /:/host' d2 "$D2/k6.sh" deploy RATE=5; assert_nonzero "$rc"
  K6_IMAGE='grafana/k6:latest' d2 "$D2/k6.sh" deploy RATE=5;          assert_nonzero "$rc"
  K6_IMAGE='evil/k6:1.0.0' d2 "$D2/k6.sh" deploy RATE=5;              assert_nonzero "$rc"
  K6_IMAGE='grafana/k6:1.8.3-with-browser' d2 "$D2/k6.sh" deploy RATE=5; assert_nonzero "$rc"
  [ "$(docker_run_calls)" = 0 ] || fail "docker run happened with a refused image"
  K6_IMAGE='grafana/k6:1.7.0' d2 "$D2/k6.sh" deploy RATE=5; assert_status "$rc" 0 "$out"
  assert_contains "$(/usr/bin/grep '^docker run' "$STUB_LOG.docker")" "grafana/k6:1.7.0"
}

test_k6_refuses_leading_zeros_and_arithmetic_errors() {
  d2_setup
  d2 "$D2/k6.sh" deploy DURATION=08m;  assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy DURATION=09m;  assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy DURATION=024m; assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy DURATION=08s;  assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy RATE=08;       assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy RATE=010;      assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy PEAK=09;       assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy SLOW_MS=00;    assert_nonzero "$rc"
  [ "$(docker_run_calls)" = 0 ] || fail "docker run happened after an arithmetic problem: $(cat "$STUB_LOG.docker")"
  [ "$(sts_calls)" = 0 ] || fail "STS call before a value was refused: $(cat "$STUB_LOG.sv")"
  d2 "$D2/k6.sh" deploy SLOW_MS=0 RATE=7 DURATION=8m; assert_status "$rc" 0 "$out"
  [ "$(sts_calls)" -ge 1 ] || fail "control: an accepted run must log an STS call, or the check above proves nothing"
}
test_k6_refuses_newlines_anywhere() {
  d2_setup
  d2 "$D2/k6.sh" deploy "RATE=5
6";                                   assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy "KIND=burn
";                                    assert_nonzero "$rc"
  d2 "$D2/k6.sh" deploy "DURATION=5m
";                                    assert_nonzero "$rc"
  K6_IMAGE=$'grafana/k6:1.8.3\nevil' d2 "$D2/k6.sh" deploy RATE=5; assert_nonzero "$rc"
  K6_IMAGE=$'evil\ngrafana/k6:1.8.3' d2 "$D2/k6.sh" deploy RATE=5; assert_nonzero "$rc"
  [ "$(docker_run_calls)" = 0 ] || fail "docker run happened with a newline in an argument"
  [ "$(sts_calls)" = 0 ] || fail "STS call before a newline was refused: $(cat "$STUB_LOG.sv")"
}
