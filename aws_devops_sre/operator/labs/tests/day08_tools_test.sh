# Tests for labs/day08/pl-probe.sh (Task 15). Sourced by run.sh; each test runs in a sandbox with the stub aws and terraform.
D8=$LABS_DIR/day08

d8_setup() {
  write_env
  export LAB_OUT_DIR="$SB/out"; mkdir -p "$LAB_OUT_DIR" "$SB/resp" "$SB/tfout"
  export STUB_RESP="$SB/resp" STUB_TF_OUT="$SB/tfout"
}
# d8_strict: a validating wrapper in front of the stub aws: ids must look like the real ones the earlier call returned,
# and a --query must be balanced (the real CLI rejects a malformed one).
d8_strict() {
  mv "$SB/bin/aws" "$SB/bin/aws.real"
  cat > "$SB/bin/aws" <<'WRAP'
#!/bin/bash
args=("$@"); n=$#; i=0; svc=; verb=; skip=0
while [ $i -lt $n ]; do
  a=${args[$i]}
  if [ "$a" = --query ]; then q=${args[$((i+1))]}
    for pair in '[]' '()' '{}'; do o=${q//[^${pair:0:1}]/}; c=${q//[^${pair:1:1}]/}; [ ${#o} -eq ${#c} ] || { echo "stub: --query unbalanced $pair: $q" >&2; exit 252; }; done
  fi
  i=$((i+1))
done
for a in "$@"; do
  if [ $skip -eq 1 ]; then skip=0; continue; fi
  case "$a" in --profile|--region|--query|--output) skip=1; continue ;; --*) continue ;; esac
  if [ -z "$svc" ]; then svc=$a; elif [ -z "$verb" ]; then verb=$a; fi
done
if [ -n "${q:-}" ]; then
  case "$svc $verb" in
    "ec2 describe-availability-zones") allow="AvailabilityZones ZoneName ZoneId" ;;
    "ec2 describe-vpc-endpoint-service-configurations") allow="ServiceConfigurations ServiceId ServiceName ServiceState AcceptanceRequired AvailabilityZones" ;;
    "ec2 describe-vpc-endpoint-service-permissions") allow="AllowedPrincipals Principal" ;;
    "ec2 describe-vpc-endpoint-connections") allow="VpcEndpointConnections ServiceId VpcEndpointId VpcEndpointOwner VpcEndpointState" ;;
    "ec2 describe-vpc-endpoints") allow="VpcEndpoints VpcEndpointId VpcEndpointType State ServiceName SubnetIds" ;;
    "elbv2 describe-target-groups") allow="TargetGroups TargetType TargetGroupArn" ;;
    "elbv2 describe-target-health") allow="TargetHealthDescriptions Target Id Port TargetHealth State Reason" ;;
    "ram get-resource-share-invitations") allow="resourceShareInvitations resourceShareName status senderAccountId" ;;
    *) allow="" ;;
  esac
  if [ -n "$allow" ]; then
    for w in $(printf '%s' "$q" | sed "s/'[^']*'//g; s/\"[^\"]*\"//g" | /usr/bin/grep -oE '[A-Za-z][A-Za-z0-9]*'); do
      case " $allow " in *" $w "*) ;; *) echo "stub: --query field '$w' is not a field of the $svc $verb output (allowed: $allow)" >&2; exit 252 ;; esac
    done
  fi
fi
val() { local k=$1 j; for ((j=0;j<n;j++)); do [ "${args[$j]}" = "$k" ] && { echo "${args[$((j+1))]}"; return; }; done; }
case "$svc $verb" in
  "ec2 describe-vpc-endpoint-service-permissions") id=$(val --service-id); case "$id" in vpce-svc-*) ;; *) echo "stub: bad service id '$id'" >&2; exit 254 ;; esac ;;
  "elbv2 describe-target-health") id=$(val --target-group-arn); case "$id" in arn:*) ;; *) echo "stub: bad target group arn '$id'" >&2; exit 254 ;; esac ;;
esac
exec "$(dirname "$0")/aws.real" "$@"
WRAP
  chmod +x "$SB/bin/aws"
}
# d8_failn N: make the Nth aws call (sts excluded) fail with "InjectedFailure"
d8_failn() {
  mv "$SB/bin/aws" "$SB/bin/aws.inner"; : > "$SB/count"
  cat > "$SB/bin/aws" <<'WRAP'
#!/bin/bash
case " $* " in *" sts get-caller-identity "*) exec "$(dirname "$0")/aws.inner" "$@" ;; esac
d=$(dirname "$0")/..
n=$(cat "$d/count"); n=$((n+1)); echo "$n" > "$d/count"
if [ "$n" = "$(cat "$d/failn" 2>/dev/null)" ]; then echo "An error occurred (InjectedFailure) when calling call number $n" >&2; exit 254; fi
exec "$(dirname "$0")/aws.inner" "$@"
WRAP
  chmod +x "$SB/bin/aws"; echo "${1:-0}" > "$SB/failn"
}
d8() { out=$(/bin/bash "$@" 2>&1 < /dev/null) && rc=0 || rc=$?; }

test_d8_probe_needs_account_b_and_calls_nothing() {
  d8_setup; write_env ENABLE_ACCOUNT_B=false
  d8 "$D8/pl-probe.sh" services
  assert_nonzero "$rc"; assert_contains "$out" "ENABLE_ACCOUNT_B"
  [ ! -s "$STUB_LOG" ] || fail "an aws call happened: $(cat "$STUB_LOG")"
}
test_d8_probe_wrong_account_b_refuses() {
  d8_setup; export STUB_ACCOUNT_B=999999999999
  d8 "$D8/pl-probe.sh" conns
  assert_nonzero "$rc"; assert_contains "$out" "999999999999"
  assert_not_contains "$(cat "$STUB_LOG")" "describe-vpc-endpoint-connections"
}
test_d8_probe_usage() {
  d8_setup
  d8 "$D8/pl-probe.sh"; assert_status "$rc" 2
  d8 "$D8/pl-probe.sh" bogus; assert_status "$rc" 2
  d8 "$D8/pl-probe.sh" services extra; assert_status "$rc" 2
}
test_d8_services_lists_principals_in_the_owning_account() {
  d8_setup; d8_strict
  printf 'vpce-svc-1' > "$SB/resp/B.any.ec2.describe-vpc-endpoint-service-configurations"
  printf 'arn:aws:iam::444444444444:root' > "$SB/resp/B.any.ec2.describe-vpc-endpoint-service-permissions"
  : > "$SB/resp/A.any.ec2.describe-vpc-endpoint-service-configurations"
  d8 "$D8/pl-probe.sh" services
  assert_status "$rc" 0 "$out"; assert_contains "$out" "allowed principals of vpce-svc-1"
  assert_contains "$out" "arn:aws:iam::444444444444:root"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|ec2 describe-vpc-endpoint-service-permissions"
  assert_not_contains "$(cat "$STUB_LOG.ctx")" "A|ap-southeast-1|ec2 describe-vpc-endpoint-service-permissions"
}
test_d8_conns_asks_both_providers() {
  d8_setup
  printf 'vpce-svc-1\tvpce-1\t444444444444\tRejected' > "$SB/resp/B.any.ec2.describe-vpc-endpoint-connections"
  d8 "$D8/pl-probe.sh" conns
  assert_status "$rc" 0 "$out"; assert_contains "$out" "Rejected"
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|ap-southeast-1|ec2 describe-vpc-endpoint-connections"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|ec2 describe-vpc-endpoint-connections"
}
test_d8_a_failed_describe_is_not_swallowed() {
  d8_setup
  echo 'ERR:An error occurred (UnauthorizedOperation) when calling the DescribeVpcEndpoints operation' > "$SB/resp/B.any.ec2.describe-vpc-endpoints"
  d8 "$D8/pl-probe.sh" endpoints
  assert_nonzero "$rc"; assert_contains "$out" "UnauthorizedOperation"
}
test_d8_nlb_without_an_alb_target_group_says_so() {
  d8_setup
  : > "$SB/resp/A.any.elbv2.describe-target-groups"
  d8 "$D8/pl-probe.sh" nlb
  assert_status "$rc" 0 "$out"; assert_contains "$out" "not up"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "describe-target-health"
}
test_d8_nlb_reads_target_health_of_each_group() {
  d8_setup; d8_strict
  printf 'arn:tg-1' > "$SB/resp/A.any.elbv2.describe-target-groups"
  printf 'arn:alb\t80\tunhealthy\tTarget.Timeout' > "$SB/resp/A.any.elbv2.describe-target-health"
  d8 "$D8/pl-probe.sh" nlb
  assert_status "$rc" 0 "$out"; assert_contains "$out" "Target.Timeout"
  assert_contains "$(cat "$STUB_LOG")" "--target-group-arn arn:tg-1"
}
test_d8_lattice_lists_in_b_and_invitations_in_a() {
  d8_setup
  d8 "$D8/pl-probe.sh" lattice
  assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|vpc-lattice list-resource-gateways"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|vpc-lattice list-resource-configurations"
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|ap-southeast-1|ram get-resource-share-invitations"
}
test_d8_every_subcommand_is_read_only() {
  d8_setup; d8_strict
  printf 'arn:tg-1' > "$SB/resp/A.any.elbv2.describe-target-groups"
  for c in azids services conns endpoints nlb lattice; do d8 "$D8/pl-probe.sh" $c; done
  local bad
  bad=$(sort -u "$STUB_LOG.sv" | /usr/bin/grep -v -E '^(ec2 describe-|elbv2 describe-|vpc-lattice list-|ram get-resource-share-invitations$|sts get-caller-identity$)' | tr '\n' ';')
  [ -z "$bad" ] || fail "non-read call(s): $bad"
}
test_d8_nlb_text_none_means_no_target_group() {
  d8_setup
  printf 'None' > "$SB/resp/A.any.elbv2.describe-target-groups"
  d8 "$D8/pl-probe.sh" nlb
  assert_status "$rc" 0 "$out"; assert_contains "$out" "not up"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "describe-target-health"
}
test_d8_services_text_none_means_no_service_and_no_permission_call() {
  d8_setup; d8_strict
  printf 'None' > "$SB/resp/any.any.ec2.describe-vpc-endpoint-service-configurations"
  d8 "$D8/pl-probe.sh" services
  assert_status "$rc" 0 "$out"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "describe-vpc-endpoint-service-permissions"
}
test_d8_the_strict_stub_rejects_bad_ids_and_queries() {
  d8_setup; d8_strict
  out=$(aws --profile lab-b ec2 describe-vpc-endpoint-service-permissions --service-id None 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "bad service id"
  out=$(aws --profile lab-a ec2 describe-vpc-endpoints --query 'VpcEndpoints[[.X' 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "unbalanced"
}

# every aws call of every subcommand may fail on its own: the subcommand must then exit non-zero (kills a dropped `|| exit 1`)
test_d8_every_failing_aws_call_fails_its_subcommand() {
  d8_setup; d8_strict
  printf 'vpce-svc-1' > "$SB/resp/any.any.ec2.describe-vpc-endpoint-service-configurations"
  printf 'arn:aws:iam::444444444444:root' > "$SB/resp/any.any.ec2.describe-vpc-endpoint-service-permissions"
  printf 'arn:tg-1' > "$SB/resp/A.any.elbv2.describe-target-groups"
  d8_failn 0
  local c n i calls=0
  for c in azids services conns endpoints nlb lattice; do
    echo 0 > "$SB/failn"; : > "$SB/count"; d8 "$D8/pl-probe.sh" $c
    assert_status "$rc" 0 "baseline $c: $out"
    n=$(cat "$SB/count")
    [ "$n" -gt 0 ] || fail "$c made no aws call"
    i=1
    while [ $i -le $n ]; do
      echo $i > "$SB/failn"; : > "$SB/count"; d8 "$D8/pl-probe.sh" $c
      [ "$rc" -ne 0 ] || fail "$c: call $i of $n failed and the subcommand still exited 0: $out"
      assert_contains "$out" "InjectedFailure"
      i=$((i+1)); calls=$((calls+1))
    done
  done
  [ "$calls" -gt 15 ] || fail "only $calls injected failures"
}
test_d8_probe_refuses_a_region_other_than_the_lab_region() {
  d8_setup; write_env REGION=eu-west-1
  d8 "$D8/pl-probe.sh" azids
  assert_nonzero "$rc"; assert_contains "$out" "ap-southeast-1"
  assert_not_contains "$(cat "$STUB_LOG")" "describe-availability-zones"
}
test_d8_services_asks_each_account_about_its_own_services() {
  d8_setup; d8_strict
  printf 'vpce-svc-b' > "$SB/resp/B.any.ec2.describe-vpc-endpoint-service-configurations"
  printf 'vpce-svc-a' > "$SB/resp/A.any.ec2.describe-vpc-endpoint-service-configurations"
  d8 "$D8/pl-probe.sh" services
  assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_LOG")" "--profile lab-b --region ap-southeast-1 ec2 describe-vpc-endpoint-service-permissions --service-id vpce-svc-b"
  assert_contains "$(cat "$STUB_LOG")" "--profile lab-a --region ap-southeast-1 ec2 describe-vpc-endpoint-service-permissions --service-id vpce-svc-a"
}

test_d8_the_strict_stub_rejects_a_renamed_query_field() {
  d8_setup; d8_strict
  out=$(aws --profile lab-b ec2 describe-vpc-endpoint-connections --query 'VpcEndpointConnections[].[VpcEndpointStat]' 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "not a field"
}
test_d8_every_query_uses_the_cli_field_names() {
  d8_setup; d8_strict
  printf 'vpce-svc-1' > "$SB/resp/any.any.ec2.describe-vpc-endpoint-service-configurations"
  printf 'arn:aws:iam::444444444444:root' > "$SB/resp/any.any.ec2.describe-vpc-endpoint-service-permissions"
  printf 'arn:tg-1' > "$SB/resp/A.any.elbv2.describe-target-groups"
  local c
  for c in azids services conns endpoints nlb lattice; do d8 "$D8/pl-probe.sh" $c; assert_status "$rc" 0 "$c: $out"; done
  assert_contains "$(cat "$STUB_LOG")" "VpcEndpointConnections[].[ServiceId,VpcEndpointId,VpcEndpointOwner,VpcEndpointState]"
  assert_contains "$(cat "$STUB_LOG")" "TargetType=='alb'"
}
