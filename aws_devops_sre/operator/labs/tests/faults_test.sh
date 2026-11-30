# Task 9: fault.sh and faults/NN.sh against a stateful fake `aws` (tests/stub-faults/aws).
# No AWS, no network. Sourced by run.sh; each test runs in a fresh sandbox.

ALL_FAULTS="01 02 03 04 05 06 07 08 09 10 11 12 13 14"
B_FAULTS="12 13 14"
RANDOM_FAULTS="01 02 03 05 06 07 08 09 10 11 12 13 14"

mut_verb() { # the call that changes things, for failure injection
  case "$1" in
    01|11|13) echo 'ec2?modify-security-group-rules' ;;
    02) echo 'elbv2?modify-target-group' ;;
    03|04|05) echo 'ecs?update-service' ;;
    06) echo 'iam?detach-role-policy' ;;
    07) echo 'application-autoscaling?register-scalable-target' ;;
    08|09) echo 'cloudfront?update-distribution' ;;
    10) echo 'wafv2?update-web-acl' ;;
    12) echo 'ec2?delete-route' ;;
    14) echo 'ec2?reject-vpc-endpoint-connections' ;;
  esac
}
rest_verb() { # the call that puts it back
  case "$1" in
    06) echo 'iam?attach-role-policy' ;;
    12) echo 'ec2?create-route' ;;
    14) echo 'ec2?accept-vpc-endpoint-connections' ;;
    *) mut_verb "$1" ;;
  esac
}
ftfo() { # ftfo LAYER key=value ...
  local layer=$1 kv j='{}'; shift
  for kv in "$@"; do
    j=$(printf '%s' "$j" | jq --arg k "${kv%%=*}" --arg v "${kv#*=}" '. + {($k): {value: $v}}')
  done
  printf '%s\n' "$j" > "$STUB_TF_OUT/$layer.json"
}
fk_setup() { # fk_setup [connection_type]
  write_env; rm -rf "$SB/state" "$SB/fk"
  FK=$SB/fk; mkdir -p "$FK" "$SB/layers/base" "$SB/layers/service" "$SB/layers/edge" "$SB/layers/xacct" "$SB/tfout"
  cp "$TESTS_DIR/stub-faults/aws" "$SB/bin/aws"; chmod +x "$SB/bin/aws"
  export FK LAYERS_DIR="$SB/layers" STUB_TF_OUT="$SB/tfout" FL_SLEEP=0 FL_TRIES=3
  local td=arn:aws:ecs:ap-southeast-1:444444444444:task-definition/opslab-app:1
  cat > "$FK/sgr.json" <<'J'
[{"SecurityGroupRuleId":"sgr-t1","GroupId":"sg-task","_acct":"A","IsEgress":false,"IpProtocol":"tcp","FromPort":8080,"ToPort":8080,"ReferencedGroupInfo":{"GroupId":"sg-alb"},"Description":"d"},
 {"SecurityGroupRuleId":"sgr-a1","GroupId":"sg-alb","_acct":"A","IsEgress":false,"IpProtocol":"tcp","FromPort":80,"ToPort":80,"PrefixListId":"pl-cf","Description":"cf"},
 {"SecurityGroupRuleId":"sgr-a2","GroupId":"sg-alb","_acct":"A","IsEgress":true,"IpProtocol":"tcp","FromPort":8080,"ToPort":8080,"ReferencedGroupInfo":{"GroupId":"sg-task"}},
 {"SecurityGroupRuleId":"sgr-p1","GroupId":"sg-ptask","_acct":"B","IsEgress":false,"IpProtocol":"tcp","FromPort":8080,"ToPort":8080,"ReferencedGroupInfo":{"GroupId":"sg-nlb"}},
 {"SecurityGroupRuleId":"sgr-n1","GroupId":"sg-nlb","_acct":"B","IsEgress":false,"IpProtocol":"tcp","FromPort":80,"ToPort":80,"CidrIpv4":"10.10.0.0/16","Description":"a to nlb"}]
J
  echo '{"sg-task":{"name":"opslab-task","_acct":"A"},"sg-alb":{"name":"opslab-alb","_acct":"A"},"sg-nlb":{"name":"opslab-b-partner-nlb","_acct":"B"},"sg-ptask":{"name":"opslab-b-partner-task","_acct":"B"}}' > "$FK/sg.json"
  echo '{"arn:tg-blue":{"name":"opslab-blue","path":"/readyz"},"arn:tg-green":{"name":"opslab-green","path":"/readyz"}}' > "$FK/tg.json"
  echo '{"arn:rule-prod":{"Actions":[{"Type":"forward","ForwardConfig":{"TargetGroups":[{"TargetGroupArn":"arn:tg-blue","Weight":100},{"TargetGroupArn":"arn:tg-green","Weight":0}]}}]}}' > "$FK/rules.json"
  echo "{\"opslab/opslab-app\":{\"td\":\"$td\",\"status\":\"ACTIVE\"}}" > "$FK/svc.json"
  jq -n --arg a "$td" '{($a): {family:"opslab-app",executionRoleArn:"arn:aws:iam::444444444444:role/opslab-ecs-execution",taskRoleArn:"arn:aws:iam::444444444444:role/opslab-ecs-task",networkMode:"awsvpc",cpu:"256",memory:"512",requiresCompatibilities:["FARGATE"],runtimePlatform:{cpuArchitecture:"ARM64",operatingSystemFamily:"LINUX"},containerDefinitions:[{name:"app",image:"x",essential:true,environment:[{name:"PORT",value:"8080"},{name:"KEEPALIVE_SECONDS",value:"75"},{name:"READY",value:"true"},{name:"TARGETS",value:"partner=http://partner.opslab.internal,team=http://team.opslab.internal,overlap=http://overlap.opslab.internal,self=http://127.0.0.1:8080/healthz"}]}],taskDefinitionArn:$a,revision:1,status:"ACTIVE",registeredAt:"2026-01-01",requiresAttributes:[],compatibilities:["EC2","FARGATE"]}}' > "$FK/td.json"
  echo '{"opslab-ecs-execution":{"attached":["arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"]}}' > "$FK/iam.json"
  echo '{"service/opslab/opslab-app":{"min":2,"max":6}}' > "$FK/as.json"
  echo '{"EDIST":{"ETag":"E1","DistributionConfig":{"Comment":"opslab edge, origin alb","DefaultCacheBehavior":{"TargetOriginId":"app","CachePolicyId":"4135ea2d-6df8-44a3-9df3-4b5a84be39ad","OriginRequestPolicyId":"b689b0a8-53d0-40ab-baf2-68738e2966ac"},"Origins":{"Quantity":1,"Items":[{"Id":"app","DomainName":"alb.example.net"}]}}}}' > "$FK/cf.json"
  echo '{"acl-id-1":{"WebACL":{"Name":"opslab-edge","Id":"acl-id-1","ARN":"arn:acl","DefaultAction":{"Allow":{}},"Description":"d","VisibilityConfig":{"SampledRequestsEnabled":true,"CloudWatchMetricsEnabled":true,"MetricName":"m"},"Capacity":10,"ManagedByFirewallManager":false,"LabelNamespace":"awswaf:x:","Rules":[{"Name":"rate-per-ip","Priority":10,"Action":{"Count":{}},"VisibilityConfig":{"SampledRequestsEnabled":true,"CloudWatchMetricsEnabled":true,"MetricName":"r"},"Statement":{"RateBasedStatement":{"Limit":100,"AggregateKeyType":"IP"}}}]},"LockToken":"tok"}}' > "$FK/waf.json"
  echo '{"rtb-b":{"_acct":"B","Tags":[{"Key":"Name","Value":"opslab-b-public"}],"Routes":[{"DestinationCidrBlock":"10.10.0.0/16","VpcPeeringConnectionId":"pcx-1","State":"active"},{"DestinationCidrBlock":"10.20.0.0/16","GatewayId":"local","State":"active"}]}}' > "$FK/rt.json"
  echo '{"vpce-1":{"service":"com.amazonaws.vpce.ap-southeast-1.vpce-svc-1","Tags":[{"Key":"Name","Value":"opslab-partner"}]}}' > "$FK/ep.json"
  echo '{"id":"vpce-svc-1","name":"com.amazonaws.vpce.ap-southeast-1.vpce-svc-1","endpoint":"vpce-1","state":"Available"}' > "$FK/vsvc.json"
  ftfo service task_sg_id=sg-task alb_sg_id=sg-alb tg_blue_arn=arn:tg-blue prod_rule_arn=arn:rule-prod cluster_name=opslab service_name=opslab-app scalable_resource_id=service/opslab/opslab-app partner_sg_id=sg-ptask
  ftfo edge distribution_id=EDIST web_acl_id=acl-id-1 web_acl_name=opslab-edge
  ftfo base rt_b_id=rtb-b vpc_a_cidr=10.10.0.0/16
  ftfo xacct connection_type="${1:-peering}" connection_id=vpce-1
  rm -rf "$SB/fkbase"; cp -R "$FK" "$SB/fkbase"
  STATE_DIR=$SB/state; REC=$STATE_DIR/hold.json
}
fk_snap() { # fk_snap [dir]
  local d=${1:-$FK} x
  { for x in sgr sg tg rules svc iam as vsvc ep; do jq -S -c . "$d/$x.json"; done
    jq -S -c 'map_values(.Routes |= sort_by(.DestinationCidrBlock))' "$d/rt.json"
    jq -S -c 'map_values(.DistributionConfig)' "$d/cf.json"; jq -S -c 'map_values(.WebACL.Rules)' "$d/waf.json"; }
}
fk_set() { jq "${@:2}" "$FK/$1.json" > "$FK/$1.json.t" && mv "$FK/$1.json.t" "$FK/$1.json"; }  # fk_set FILE jq-args...
fx() { local nn=$1; shift; /bin/bash "$LABS_DIR/faults/$nn.sh" "$@" 2>&1 < /dev/null; }
fxs() { /bin/bash "$LABS_DIR/fault.sh" "$@" 2>&1; }
ctype_for() { case "$1" in 14) echo privatelink ;; *) echo peering ;; esac; }

cycle() {
  local nn=$1 base changed saved saved2 other out rc
  fk_setup "$(ctype_for "$nn")"; base=$(fk_snap)
  out=$(fx "$nn" check) && rc=0 || rc=$?; assert_status $rc 0 "check: $out"
  assert_no_mutating
  assert_eq "$(fk_snap)" "$base"
  out=$(fx "$nn" inject -y) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  changed=$(fk_snap); [ "$changed" != "$base" ] || fail "inject changed nothing"
  [ -f "$REC" ] || fail "no record"
  assert_contains "$(ls -l "$REC")" "-rw-------"
  saved=$(jq -S -c .orig "$REC"); [ "$saved" != null ] || fail "no saved original"
  out=$(fx "$nn" inject -y) && rc=0 || rc=$?; assert_nonzero $rc "second inject"
  saved2=$(jq -S -c .orig "$REC"); assert_eq "$saved2" "$saved"
  assert_eq "$(fk_snap)" "$changed"
  other=01; [ "$nn" != 01 ] || other=02
  out=$(fx "$other" inject -y) && rc=0 || rc=$?; assert_nonzero $rc "only one active"
  assert_eq "$(fk_snap)" "$changed"
  out=$(fx "$nn" restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(fk_snap)" "$base"
  [ ! -e "$REC" ] || fail "record kept after restore"
  out=$(fx "$nn" restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_contains "$out" "Nothing to restore"
  out=$(fx "$nn" inject -y) && rc=0 || rc=$?; assert_status $rc 0 "re-inject: $out"
  out=$(fx "$nn" restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(fk_snap)" "$base"
}
midfail() {
  local nn=$1 base out rc
  fk_setup "$(ctype_for "$nn")"; base=$(fk_snap)
  export FK_FAIL="$(mut_verb "$nn")"
  out=$(fx "$nn" inject -y) && rc=0 || rc=$?; assert_nonzero $rc "inject must fail"
  [ -f "$REC" ] || fail "no restorable record after failure"
  unset FK_FAIL
  out=$(fx "$nn" restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(fk_snap)" "$base"
  [ ! -e "$REC" ] || fail "record kept"
}
repaired() {
  local nn=$1 base out rc
  fk_setup "$(ctype_for "$nn")"; base=$(fk_snap)
  out=$(fx "$nn" inject -y) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  cp "$SB/fkbase/"*.json "$FK/"        # something else (a Terraform apply) put it back
  : > "$STUB_LOG.sv"
  out=$(fx "$nn" restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_contains "$out" "already"
  assert_no_mutating
  [ ! -e "$REC" ] || fail "record kept"
  assert_eq "$(fk_snap)" "$base"
}
wrongacct() {
  local nn=$1 base out rc
  fk_setup "$(ctype_for "$nn")"; base=$(fk_snap)
  export STUB_ACCOUNT=999999999999 STUB_ACCOUNT_B=999999999999
  out=$(fx "$nn" inject -y) && rc=0 || rc=$?; assert_nonzero $rc "wrong account"
  assert_no_mutating; assert_eq "$(fk_snap)" "$base"; [ ! -e "$REC" ] || fail "record written"
  unset STUB_ACCOUNT STUB_ACCOUNT_B
  out=$(fx "$nn" inject -y) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  local changed; changed=$(fk_snap)
  export STUB_ACCOUNT=999999999999 STUB_ACCOUNT_B=999999999999
  : > "$STUB_LOG.sv"
  out=$(fx "$nn" restore) && rc=0 || rc=$?; assert_nonzero $rc "wrong account restore"
  assert_no_mutating; assert_eq "$(fk_snap)" "$changed"; [ -f "$REC" ] || fail "record lost"
}
restorefail() {
  local nn=$1 base out rc
  fk_setup "$(ctype_for "$nn")"; base=$(fk_snap)
  fx "$nn" inject -y > /dev/null
  export FK_FAIL="$(rest_verb "$nn")"
  out=$(fx "$nn" restore) && rc=0 || rc=$?; assert_nonzero $rc "restore must fail"
  [ -f "$REC" ] || fail "record deleted although restore failed"
  unset FK_FAIL
  out=$(fx "$nn" restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(fk_snap)" "$base"
}
boff() {
  local nn=$1 out rc
  fk_setup "$(ctype_for "$nn")"; write_env ENABLE_ACCOUNT_B=false
  out=$(fx "$nn" inject -y) && rc=0 || rc=$?; assert_nonzero $rc "B off"
  [ ! -s "$STUB_LOG" ] || fail "aws was called with B off: $(cat "$STUB_LOG")"
}
test_fault_cycle_01() { cycle 01; }
test_fault_midfail_01() { midfail 01; }
test_fault_repaired_01() { repaired 01; }
test_fault_wrongacct_01() { wrongacct 01; }
test_fault_cycle_02() { cycle 02; }
test_fault_midfail_02() { midfail 02; }
test_fault_repaired_02() { repaired 02; }
test_fault_wrongacct_02() { wrongacct 02; }
test_fault_cycle_03() { cycle 03; }
test_fault_midfail_03() { midfail 03; }
test_fault_repaired_03() { repaired 03; }
test_fault_wrongacct_03() { wrongacct 03; }
test_fault_cycle_04() { cycle 04; }
test_fault_midfail_04() { midfail 04; }
test_fault_repaired_04() { repaired 04; }
test_fault_wrongacct_04() { wrongacct 04; }
test_fault_cycle_05() { cycle 05; }
test_fault_midfail_05() { midfail 05; }
test_fault_repaired_05() { repaired 05; }
test_fault_wrongacct_05() { wrongacct 05; }
test_fault_cycle_06() { cycle 06; }
test_fault_midfail_06() { midfail 06; }
test_fault_repaired_06() { repaired 06; }
test_fault_wrongacct_06() { wrongacct 06; }
test_fault_cycle_07() { cycle 07; }
test_fault_midfail_07() { midfail 07; }
test_fault_repaired_07() { repaired 07; }
test_fault_wrongacct_07() { wrongacct 07; }
test_fault_cycle_08() { cycle 08; }
test_fault_midfail_08() { midfail 08; }
test_fault_repaired_08() { repaired 08; }
test_fault_wrongacct_08() { wrongacct 08; }
test_fault_cycle_09() { cycle 09; }
test_fault_midfail_09() { midfail 09; }
test_fault_repaired_09() { repaired 09; }
test_fault_wrongacct_09() { wrongacct 09; }
test_fault_cycle_10() { cycle 10; }
test_fault_midfail_10() { midfail 10; }
test_fault_repaired_10() { repaired 10; }
test_fault_wrongacct_10() { wrongacct 10; }
test_fault_cycle_11() { cycle 11; }
test_fault_midfail_11() { midfail 11; }
test_fault_repaired_11() { repaired 11; }
test_fault_wrongacct_11() { wrongacct 11; }
test_fault_cycle_12() { cycle 12; }
test_fault_midfail_12() { midfail 12; }
test_fault_repaired_12() { repaired 12; }
test_fault_wrongacct_12() { wrongacct 12; }
test_fault_cycle_13() { cycle 13; }
test_fault_midfail_13() { midfail 13; }
test_fault_repaired_13() { repaired 13; }
test_fault_wrongacct_13() { wrongacct 13; }
test_fault_cycle_14() { cycle 14; }
test_fault_midfail_14() { midfail 14; }
test_fault_repaired_14() { repaired 14; }
test_fault_wrongacct_14() { wrongacct 14; }
test_fault_boff_12() { boff 12; }
test_fault_boff_13() { boff 13; }
test_fault_boff_14() { boff 14; }
test_fault_restorefail_01() { restorefail 01; }
test_fault_restorefail_02() { restorefail 02; }
test_fault_restorefail_03() { restorefail 03; }
test_fault_restorefail_04() { restorefail 04; }
test_fault_restorefail_05() { restorefail 05; }
test_fault_restorefail_06() { restorefail 06; }
test_fault_restorefail_07() { restorefail 07; }
test_fault_restorefail_08() { restorefail 08; }
test_fault_restorefail_09() { restorefail 09; }
test_fault_restorefail_10() { restorefail 10; }
test_fault_restorefail_11() { restorefail 11; }
test_fault_restorefail_12() { restorefail 12; }
test_fault_restorefail_13() { restorefail 13; }
test_fault_restorefail_14() { restorefail 14; }

# ---------- fault.sh ----------
test_fault_targets_lists_numbers_and_days_only() {
  fk_setup
  out=$(fxs targets) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 14
  bad=$(printf '%s\n' "$out" | /usr/bin/grep -Ev '^[0-9][0-9] [0-9]-[0-9]$' || true)
  assert_eq "$bad" ""
  [ ! -s "$STUB_LOG" ] || fail "targets called aws"
}
test_fault_random_blind_and_single() {
  fk_setup
  out=$(fxs random --days 2-6 -y) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  n=$(jq -r .fault "$REC"); case "$n" in 0[1-9]|1[0-4]) ;; *) fail "bad number '$n'" ;; esac
  assert_not_contains "$out" "$n"
  assert_not_contains "$(ls -a "$STATE_DIR")" "$n"
  assert_contains "$(ls -l "$REC")" "-rw-------"
  [ "$(printf '%s' "$n" | tr -d '0')" -le 11 ] || fail "fault $n outside days 2-6 or needs B"
  out=$(fxs random --days 2-6 -y) && rc=0 || rc=$?; assert_nonzero $rc "second random"
  assert_not_contains "$out" "$n"
  out=$(fxs restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(fk_snap)" "$(fk_snap "$SB/fkbase")"
  out=$(fxs restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"; assert_contains "$out" "Nothing to restore"
}
test_fault_random_confirm_declined_changes_nothing() {
  fk_setup; base=$(fk_snap)
  out=$(printf 'n\n' | /bin/bash "$LABS_DIR/fault.sh" random --days 2-6 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(fk_snap)" "$base"; [ ! -e "$REC" ] || fail "record written"
  assert_no_mutating
}
test_fault_random_respects_days_and_state() {
  fk_setup
  out=$(fxs random --days 1-1 -y) && rc=0 || rc=$?; assert_nonzero $rc "$out"
  out=$(fxs random --days 7-9 -y) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  n=$(jq -r .fault "$REC"); case "$n" in 12|13) ;; *) fail "peering state allows 12/13 only, got $n" ;; esac
}
test_fault_random_without_b_never_picks_b() {
  fk_setup; write_env ENABLE_ACCOUNT_B=false
  out=$(fxs random --days 7-9 -y) && rc=0 || rc=$?; assert_nonzero $rc "$out"
  [ ! -e "$REC" ] || fail "record written"
}
test_fault_random_bad_days() {
  fk_setup
  for d in "" 6-2 a-b 2 0-12; do
    out=$(fxs random --days "$d" -y) && rc=0 || rc=$?; assert_nonzero $rc "days '$d'"
  done
  assert_no_mutating
}
test_fault_reveal_only_after_inject_and_confirms() {
  fk_setup
  out=$(printf 'y\n' | /bin/bash "$LABS_DIR/fault.sh" reveal 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$out" "## Fault"
  fxs random --days 2-6 -y >/dev/null
  n=$(jq -r .fault "$REC")
  out=$(printf 'n\n' | /bin/bash "$LABS_DIR/fault.sh" reveal 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$out" "$n"
  out=$(printf 'y\n' | /bin/bash "$LABS_DIR/fault.sh" reveal 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "Fault $n"
  [ "$(printf '%s\n' "$out" | /usr/bin/grep -c '^## Fault')" -le 1 ] || fail "more than one section shown"
}
test_fault_inject_confirm_prompt() {
  fk_setup; base=$(fk_snap)
  out=$(printf 'n\n' | /bin/bash "$LABS_DIR/faults/01.sh" inject 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(fk_snap)" "$base"; [ ! -e "$REC" ] || fail "record written"
  out=$(printf 'y\n' | /bin/bash "$LABS_DIR/faults/01.sh" inject 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; [ "$(fk_snap)" != "$base" ] || fail "no change after yes"
}
test_fault_layer_missing_names_the_day() {
  fk_setup; echo '{}' > "$STUB_TF_OUT/service.json"; base=$(fk_snap)
  out=$(fx 01 inject -y) && rc=0 || rc=$?; assert_nonzero $rc
  assert_contains "$out" "Day"; assert_eq "$(fk_snap)" "$base"; [ ! -e "$REC" ] || fail "record written"
}
test_fault_waf_absent_names_day5() {
  fk_setup; ftfo edge distribution_id=EDIST; base=$(fk_snap)
  out=$(fx 10 inject -y) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "Day 5"
  assert_eq "$(fk_snap)" "$base"
}
test_fault_restore_needs_no_terraform() {
  fk_setup; base=$(fk_snap)
  fx 07 inject -y >/dev/null
  rm -f "$SB/bin/terraform"
  out=$(fx 07 restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(fk_snap)" "$base"
}
test_fault_files_and_scripts_are_neutral() {
  ls "$LABS_DIR/faults" | /usr/bin/grep -Ev '^([0-9][0-9]\.sh|SOLUTION\.md)$' && fail "unexpected file in faults/" || true
  [ "$(ls "$LABS_DIR/faults"/[0-9][0-9].sh | wc -l | tr -d ' ')" = 14 ] || fail "need 14 scripts"
  for f in "$LABS_DIR"/faults/[0-9][0-9].sh "$LABS_DIR/fault.sh"; do
    /usr/bin/grep -q 'set -euo pipefail' "$f" || fail "$f: set -euo pipefail"
    /usr/bin/grep -q 'lib/common.sh' "$f" || fail "$f: sources common.sh"
    /usr/bin/grep -Eq 'local [a-z_]+=\$\(' "$f" && fail "$f: local x=\$(...)" || true
    bash -n "$f" || fail "$f: syntax"
  done
  for n in $ALL_FAULTS; do /usr/bin/grep -q "^# DAYS: [0-9]-[0-9]$" "$LABS_DIR/faults/$n.sh" || fail "$n: DAYS header"
    /usr/bin/grep -q "^## Fault $n" "$LABS_DIR/faults/SOLUTION.md" || fail "SOLUTION lacks $n"; done
}
test_fault_targets_file_valid() {
  jq -e 'type == "object" and (keys | length) > 10' "$LABS_DIR/fault-targets.json" >/dev/null || fail "fault-targets.json"
}

# ---------- fix round 1 ----------
mut_verb_of() { mut_verb "$1" | tr '?' ' '; }
test_fault_r1_random_output_identical_on_success() {
  local nn first= out rc o1= cur
  for nn in $RANDOM_FAULTS; do
    fk_setup "$(ctype_for "$nn")"; rm -rf "$STATE_DIR"
    out=$(FAULT_ONLY=$nn fxs random --days 1-9 -y) && rc=0 || rc=$?
    assert_status $rc 0 "random $nn: $out"
    [ -z "$first" ] && first=$out
    assert_eq "$out" "$first"
    cur=$(fxs restore) && rc=0 || rc=$?
    assert_status $rc 0 "restore $nn: $cur"
    [ -z "$o1" ] && o1=$cur
    assert_eq "$cur" "$o1"
    assert_not_contains "$cur" "minute"
  done
  assert_contains "$first" "three loops in parallel"
}
test_fault_r1_random_output_identical_on_failure() {
  local nn first= out rc
  for nn in $RANDOM_FAULTS; do
    fk_setup "$(ctype_for "$nn")"; rm -rf "$STATE_DIR"
    export FK_FAIL="$(mut_verb "$nn")"
    out=$(FAULT_ONLY=$nn fxs random --days 1-9 -y) && rc=0 || rc=$?
    assert_nonzero $rc "random $nn"
    [ -z "$first" ] && first=$out
    assert_eq "$out" "$first"
    assert_not_contains "$out" "update-"
    assert_not_contains "$out" "calling"
    unset FK_FAIL
    fxs restore > /dev/null
  done
}
test_fault_r1_random_prompt_names_both_accounts_when_b_is_possible() {
  fk_setup; out=$(printf 'n\n' | /bin/bash "$LABS_DIR/fault.sh" random --days 7-9 2>&1) || true
  assert_contains "$out" "444444444444"; assert_contains "$out" "555555555555"
  out=$(printf 'n\n' | /bin/bash "$LABS_DIR/fault.sh" random --days 2-6 2>&1) || true
  assert_contains "$out" "444444444444"; assert_not_contains "$out" "555555555555"
}
test_fault_r1_save_never_overwrites() {
  fk_setup; mkdir -p "$STATE_DIR"; echo '{"fault":"07"}' > "$REC"
  out=$(fx 02 inject -y) && rc=0 || rc=$?; assert_nonzero $rc
  assert_eq "$(cat "$REC")" '{"fault":"07"}'
}
test_fault_r1_original_read_again_after_confirm() {
  fk_setup
  out=$( { sleep 2; fk_set as '."service/opslab/opslab-app" = {min:1,max:3}'; echo y; } | /bin/bash "$LABS_DIR/faults/07.sh" inject 2>&1 ) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(jq -c .orig.min "$REC")" 1
  assert_eq "$(jq -c .orig.max "$REC")" 3
}
test_fault_r1_corrupt_records_are_refused_with_a_way_out() {
  fk_setup; mkdir -p "$STATE_DIR"; base=$(fk_snap)
  for body in '' 'garbage' '[]' '{}' '{"fault":"../../../x","side":"A","a":"1","b":"2","handle":{},"orig":{},"new":{}}' '{"fault":"99","side":"A","a":"4","b":"5","handle":{},"orig":{},"new":{}}'; do
    printf '%s' "$body" > "$REC"
    out=$(fxs restore) && rc=0 || rc=$?; assert_nonzero $rc "restore of '$body'"
    assert_contains "$out" "forget"; assert_not_contains "$out" "No such file"
    out=$(fx 01 inject -y) && rc=0 || rc=$?; assert_nonzero $rc
    out=$(fxs random --days 2-6 -y) && rc=0 || rc=$?; assert_nonzero $rc
  done
  assert_eq "$(fk_snap)" "$base"
  out=$(printf 'y\n' | /bin/bash "$LABS_DIR/fault.sh" forget 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  [ ! -e "$REC" ] || fail "record kept after forget"
  out=$(printf 'y\n' | /bin/bash "$LABS_DIR/fault.sh" forget 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"; assert_contains "$out" "Nothing"
}
test_fault_r1_symlink_record_is_refused_and_forgettable() {
  fk_setup; mkdir -p "$STATE_DIR"; ln -s "$SB/nowhere" "$REC"
  out=$(fx 01 inject -y) && rc=0 || rc=$?; assert_nonzero $rc
  out=$(fxs restore) && rc=0 || rc=$?; assert_nonzero $rc
  printf 'y\n' | /bin/bash "$LABS_DIR/fault.sh" forget > /dev/null 2>&1
  [ ! -L "$REC" ] && [ ! -e "$REC" ] || fail "symlink kept"
  fx 01 inject -y > /dev/null; cp "$REC" "$SB/real.json"; rm -f "$REC"; ln -s "$SB/real.json" "$REC"
  out=$(fxs restore) && rc=0 || rc=$?; assert_nonzero $rc
}
test_fault_r1_restore_ignores_unrelated_account_id_on_the_other_side() {
  fk_setup; fx 01 inject -y > /dev/null
  write_env ACCOUNT_B_ID=666666666666
  out=$(fx 01 restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
}
test_fault_r1_restore_refuses_other_account() {
  fk_setup; fx 01 inject -y > /dev/null; changed=$(fk_snap)
  write_env ACCOUNT_A_ID=777777777777; export STUB_ACCOUNT=777777777777
  out=$(fx 01 restore) && rc=0 || rc=$?; assert_nonzero $rc; assert_eq "$(fk_snap)" "$changed"
}
test_fault_r1_third_value_is_not_overwritten() {
  fk_setup; fx 07 inject -y > /dev/null
  fk_set as '."service/opslab/opslab-app" = {min:1,max:10}'
  out=$(fx 07 restore) && rc=0 || rc=$?; assert_nonzero $rc "$out"
  assert_contains "$out" "forget"
  assert_eq "$(jq -c '."service/opslab/opslab-app"' "$FK/as.json")" '{"min":1,"max":10}'
  [ -f "$REC" ] || fail "record dropped"
  fk_setup; fx 04 inject -y > /dev/null
  fk_set svc '."opslab/opslab-app".td = "arn:aws:ecs:ap-southeast-1:444444444444:task-definition/opslab-app:9"'
  out=$(fx 04 restore) && rc=0 || rc=$?; assert_nonzero $rc
  assert_contains "$(cat "$FK/svc.json")" "opslab-app:9"
}
test_fault_r1_fault10_restore_removes_only_its_own_rule() {
  fk_setup; fx 10 inject -y > /dev/null
  fk_set waf '."acl-id-1".WebACL.Rules += [{"Name":"later","Priority":5,"Action":{"Count":{}},"VisibilityConfig":{"SampledRequestsEnabled":true,"CloudWatchMetricsEnabled":true,"MetricName":"l"},"Statement":{"RateBasedStatement":{"Limit":10,"AggregateKeyType":"IP"}}}]'
  out=$(fx 10 restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(jq -c '[."acl-id-1".WebACL.Rules[].Name] | sort' "$FK/waf.json")" '["later","rate-per-ip"]'
  [ ! -e "$REC" ] || fail "record kept"
}
test_fault_r1_gone_object_has_a_way_out_and_nothing_is_created() {
  fk_setup; fx 02 inject -y > /dev/null
  fk_set tg 'del(."arn:tg-blue")'
  out=$(fx 02 restore) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "forget"
  assert_not_contains "$out" "could not read"
  fk_setup; fx 07 inject -y > /dev/null
  fk_set as '{}'
  out=$(fx 07 restore) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "forget"
  assert_eq "$(cat "$FK/as.json")" '{}'
  out=$(printf 'y\n' | /bin/bash "$LABS_DIR/fault.sh" forget 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
}
test_fault_r1_service_replaced_after_teardown_is_a_third_value() {
  fk_setup; fx 03 inject -y > /dev/null
  fk_set svc 'del(."opslab/opslab-app")'
  out=$(fx 03 restore) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "forget"
}
test_fault_r1_targets_must_carry_the_lab_prefix() {
  fk_setup; base=$(fk_snap)
  fk_set sg '."sg-task".name = "prod-task"'
  out=$(fx 01 inject -y) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "NAME_PREFIX"
  fk_setup
  ftfo service task_sg_id=sg-task alb_sg_id=sg-alb tg_blue_arn=arn:tg-blue prod_rule_arn=arn:rule-prod cluster_name=prod service_name=payments scalable_resource_id=service/prod/payments partner_sg_id=sg-ptask
  fk_set as '. + {"service/prod/payments":{"min":2,"max":6}}'
  out=$(fx 07 inject -y) && rc=0 || rc=$?; assert_nonzero $rc; [ ! -e "$REC" ] || fail "record written"
  assert_eq "$(jq -c '."service/prod/payments"' "$FK/as.json")" '{"min":2,"max":6}'
}
test_fault_r1_restore_checks_the_prefix_of_a_tampered_record() {
  fk_setup; fx 01 inject -y > /dev/null
  jq '.handle = {group:"sg-alb", rule:"sgr-a1"} | .new = {p:"tcp",f:80,t:80,cidr:null,pl:"pl-cf",ref:null,desc:"cf"} | .orig = (.new | .f = 8443 | .t = 8443)' "$REC" > "$REC.t" && mv "$REC.t" "$REC"; chmod 600 "$REC"
  fk_set sg '."sg-alb".name = "prod-alb"'
  fk_set sgr 'map(if .SecurityGroupRuleId == "sgr-t1" then .FromPort = 8080 | .ToPort = 8080 else . end)'
  changed=$(fk_snap)
  out=$(fx 01 restore) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "NAME_PREFIX"; assert_eq "$(fk_snap)" "$changed"
}
test_fault_r1_save_refuses_to_replace_a_record() {
  fk_setup; fx 07 inject -y > /dev/null; keep=$(cat "$REC")
  out=$(/bin/bash -c ". '$LABS_DIR/lib/common.sh'; . '$LABS_DIR/fault.sh'; load_env; fl_paths; F_ID=02; F_SIDE=A; fl_save '{}' '{}' '{}' null" 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(cat "$REC")" "$keep"
}
test_fault_r1_fault02_follows_the_live_target_group() {
  fk_setup
  fk_set rules '."arn:rule-prod".Actions[0].ForwardConfig.TargetGroups = [{"TargetGroupArn":"arn:tg-blue","Weight":0},{"TargetGroupArn":"arn:tg-green","Weight":100}]'
  fx 02 inject -y > /dev/null
  assert_eq "$(jq -r '."arn:tg-green".path' "$FK/tg.json")" "/health"
  assert_eq "$(jq -r '."arn:tg-blue".path' "$FK/tg.json")" "/readyz"
}
test_fault_r1_noop_change_is_refused() {
  fk_setup; fk_set tg '."arn:tg-blue".path = "/health"'
  out=$(fx 02 inject -y) && rc=0 || rc=$?; assert_nonzero $rc; [ ! -e "$REC" ] || fail "record written"
  fk_setup; fk_set td 'map_values(.containerDefinitions[0].environment |= map(if .name == "READY" then .value = "false" else . end))'
  out=$(fx 03 inject -y) && rc=0 || rc=$?; assert_nonzero $rc; [ ! -e "$REC" ] || fail "record written"
}
test_fault_r1_fault04_uses_a_short_keepalive_and_05_uses_self() {
  fk_setup; fx 04 inject -y > /dev/null
  t=$(jq -r 'to_entries | max_by(.key) | .value.containerDefinitions[0].environment[] | select(.name == "KEEPALIVE_SECONDS").value' "$FK/td.json")
  [ "$t" -le 5 ] || fail "keepalive $t"
  fk_setup; fx 05 inject -y > /dev/null
  t=$(jq -r 'to_entries | max_by(.key) | .value.containerDefinitions[0].environment[] | select(.name == "TARGETS").value' "$FK/td.json")
  assert_contains "$t" "self=http://127.0.0.1:8080/slow?ms="
  assert_contains "$t" "team=http://team.opslab.internal"
}
test_fault_r1_fault08_is_not_picked_without_a_domain() {
  fk_setup; write_env DOMAIN_NAME=
  out=$(FAULT_ONLY=08 fxs random --days 4-6 -y) && rc=0 || rc=$?; assert_nonzero $rc
  fk_setup
  out=$(FAULT_ONLY=08 fxs random --days 4-6 -y) && rc=0 || rc=$?; assert_status $rc 0 "$out"
}
test_fault_r1_fault11_keeps_the_source() {
  fk_setup; fx 11 inject -y > /dev/null
  assert_eq "$(jq -r '.[] | select(.SecurityGroupRuleId == "sgr-a1") | .PrefixListId' "$FK/sgr.json")" pl-cf
  assert_eq "$(jq -r '.[] | select(.SecurityGroupRuleId == "sgr-a1") | .FromPort' "$FK/sgr.json")" 81
}
test_fault_r1_cloudfront_null_original_and_legacy() {
  fk_setup; fk_set cf '.EDIST.DistributionConfig.DefaultCacheBehavior |= del(.OriginRequestPolicyId)'; base=$(fk_snap)
  fx 08 inject -y > /dev/null
  [ "$(fk_snap)" != "$base" ] || fail "no change"
  out=$(fx 08 restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(fk_snap)" "$base"
  fk_setup; fk_set cf '.EDIST.DistributionConfig.DefaultCacheBehavior.ForwardedValues = {"QueryString":false}'
  out=$(fx 09 inject -y) && rc=0 || rc=$?; assert_nonzero $rc
}
test_fault_r1_no_app_container_is_refused() {
  fk_setup; fk_set td 'map_values(.containerDefinitions[0].name = "web")'
  out=$(fx 04 inject -y) && rc=0 || rc=$?; assert_nonzero $rc; [ ! -e "$REC" ] || fail "record written"
}
test_fault_r1_fault14_state_case_and_slow_accept() {
  fk_setup privatelink; fx 14 inject -y > /dev/null
  assert_eq "$(jq -r .state "$FK/vsvc.json")" Rejected
  out=$(fx 14 restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(jq -r .state "$FK/vsvc.json")" Available
}
test_fault_r1_lab_environment_is_cleaned() {
  fk_setup; export TF_VAR_x=1
  out=$(fx 01 inject -y) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "TF_VAR"
  out=$(fxs random --days 2-6 -y) && rc=0 || rc=$?; assert_nonzero $rc
}
noop_inject() { # the API call "succeeds" but nothing changes: inject must notice
  local nn=$1 out rc base
  fk_setup "$(ctype_for "$nn")"; base=$(fk_snap)
  export FK_NOOP="$(mut_verb "$nn")"
  out=$(fx "$nn" inject -y) && rc=0 || rc=$?; assert_nonzero $rc "inject should notice a silent no-op"
  [ -f "$REC" ] || fail "record missing"
  unset FK_NOOP
  out=$(fx "$nn" restore) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(fk_snap)" "$base"
}
noop_restore() { # restore call "succeeds" but nothing changes: restore must keep the record
  local nn=$1 out rc
  fk_setup "$(ctype_for "$nn")"
  fx "$nn" inject -y > /dev/null
  export FK_NOOP="$(rest_verb "$nn")"
  out=$(fx "$nn" restore) && rc=0 || rc=$?; assert_nonzero $rc "restore should notice"
  [ -f "$REC" ] || fail "record dropped after an unverified restore"
}
test_fault_r1_noop_inject_01() { noop_inject 01; }
test_fault_r1_noop_restore_01() { noop_restore 01; }
test_fault_r1_noop_inject_02() { noop_inject 02; }
test_fault_r1_noop_restore_02() { noop_restore 02; }
test_fault_r1_noop_inject_03() { noop_inject 03; }
test_fault_r1_noop_restore_03() { noop_restore 03; }
test_fault_r1_noop_inject_04() { noop_inject 04; }
test_fault_r1_noop_restore_04() { noop_restore 04; }
test_fault_r1_noop_inject_05() { noop_inject 05; }
test_fault_r1_noop_restore_05() { noop_restore 05; }
test_fault_r1_noop_inject_06() { noop_inject 06; }
test_fault_r1_noop_restore_06() { noop_restore 06; }
test_fault_r1_noop_inject_07() { noop_inject 07; }
test_fault_r1_noop_restore_07() { noop_restore 07; }
test_fault_r1_noop_inject_08() { noop_inject 08; }
test_fault_r1_noop_restore_08() { noop_restore 08; }
test_fault_r1_noop_inject_09() { noop_inject 09; }
test_fault_r1_noop_restore_09() { noop_restore 09; }
test_fault_r1_noop_inject_10() { noop_inject 10; }
test_fault_r1_noop_restore_10() { noop_restore 10; }
test_fault_r1_noop_inject_11() { noop_inject 11; }
test_fault_r1_noop_restore_11() { noop_restore 11; }
test_fault_r1_noop_inject_12() { noop_inject 12; }
test_fault_r1_noop_restore_12() { noop_restore 12; }
test_fault_r1_noop_inject_13() { noop_inject 13; }
test_fault_r1_noop_restore_13() { noop_restore 13; }
test_fault_r1_noop_inject_14() { noop_inject 14; }
test_fault_r1_noop_restore_14() { noop_restore 14; }

# ---------- fix round 2 ----------
RECIPE="Send steady traffic while you diagnose: run three loops in parallel, each requesting the same URL and then pausing a random 1 to 3 seconds, for about ten minutes."
test_fault_r2_fault04_is_a_named_drill_not_a_random_pick() {
  fk_setup
  for i in 1 2 3 4 5; do rm -rf "$STATE_DIR"; out=$(fxs random --days 2-2 -y) && rc=0 || rc=$?
    if [ $rc -eq 0 ]; then [ "$(jq -r .fault "$REC")" != 04 ] || fail "random picked 04"; fxs restore > /dev/null; fi; done
  out=$(FAULT_ONLY=04 fxs random --days 2-6 -y) && rc=0 || rc=$?; assert_nonzero $rc
  assert_not_contains "$out" "manual"
  out=$(fxs targets); assert_contains "$out" "04 2-6"
  out=$(fx 04 inject -y) && rc=0 || rc=$?; assert_status $rc 0 "$out"
}
test_fault_r2_one_recipe_everywhere() {
  fk_setup
  out=$(FAULT_ONLY=01 fxs random --days 2-6 -y); assert_contains "$out" "$RECIPE"
  /usr/bin/grep -qF "$RECIPE" "$LABS_DIR/faults/SOLUTION.md" || fail "SOLUTION lacks the recipe"
  /usr/bin/grep -q 'sleep 3\|sleep 2' "$LABS_DIR/faults/SOLUTION.md" && fail "second recipe in SOLUTION" || true
  /usr/bin/grep -q 'may be zero' "$LABS_DIR/faults/SOLUTION.md" || fail "SOLUTION lacks the low-rate statement"
}
test_fault_r2_solution_recovery_commands_carry_the_toggles() {
  S=$LABS_DIR/faults/SOLUTION.md
  /usr/bin/grep -qF -- "-var enable_privatelink=true" "$S" || fail "14 without the toggle"
  /usr/bin/grep -q 'xacct.local.tfvars' "$S" || fail "no local tfvars rule"
  /usr/bin/grep -q 'scaling_mode' "$S" || fail "07 scaling values"
  /usr/bin/grep -q 'Day 3: ./up.sh day3' "$LABS_DIR/faults/07.sh" && fail "07 hint"
  /usr/bin/grep -qi 'ENI side' "$S" && fail "RA from a CloudFront ENI"
  /usr/bin/grep -q 'same organization\|same Organization' "$S" || fail "RA organisation condition"
  /usr/bin/grep -q 'another prefix' "$LABS_DIR/fault.sh" && fail "advises another prefix" || true
}
test_fault_r2_check_runs_the_precondition_of_inject() {
  fk_setup; fk_set tg '."arn:tg-blue".path = "/health"'
  out=$(fx 02 check) && rc=0 || rc=$?; assert_nonzero $rc
  fk_setup; fk_set td 'map_values(.containerDefinitions[0].environment |= map(select(.name != "TARGETS" or true) | if .name == "TARGETS" then .value = "partner=http://x" else . end))'
  out=$(fx 05 check) && rc=0 || rc=$?; assert_nonzero $rc
  fk_setup; : > "$STUB_LOG.sv"
  out=$(fx 03 check) && rc=0 || rc=$?; assert_status $rc 0 "$out"; assert_no_mutating
  out=$(FAULT_ONLY=02 fxs random --days 2-6 -y) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  fk_setup; fk_set tg '."arn:tg-blue".path = "/health"'
  out=$(FAULT_ONLY=02 fxs random --days 2-6 -y) && rc=0 || rc=$?; assert_nonzero $rc
}
test_fault_r2_directory_record_and_empty_orig() {
  fk_setup; mkdir -p "$STATE_DIR"; mkdir "$REC"
  out=$(fxs restore) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "forget"
  out=$(printf 'y\n' | /bin/bash "$LABS_DIR/fault.sh" forget 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  [ ! -e "$REC" ] || fail "directory kept"
  fk_setup; fx 07 inject -y > /dev/null
  jq '.orig = {} | .new = {}' "$REC" > "$REC.t" && mv "$REC.t" "$REC"; chmod 600 "$REC"; : > "$STUB_LOG.sv"
  out=$(fx 07 restore) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "forget"; assert_no_mutating
}
test_fault_r2_restore_refusals_name_nothing() {
  fk_setup; fx 01 inject -y > /dev/null
  jq '.handle = {group:"sg-alb", rule:"sgr-a1"}' "$REC" > "$REC.t" && mv "$REC.t" "$REC"; chmod 600 "$REC"
  fk_set sg '."sg-alb".name = "prod-alb"'
  out=$(fxs restore) && rc=0 || rc=$?; assert_nonzero $rc; assert_not_contains "$out" "prod-alb"
  fk_setup; fx 12 inject -y > /dev/null; write_env ENABLE_ACCOUNT_B=false
  out=$(fxs restore) && rc=0 || rc=$?; assert_nonzero $rc
  assert_not_contains "$out" "account B"; assert_not_contains "$out" "ENABLE_ACCOUNT_B"
}
test_fault_r2_record_size_does_not_depend_on_the_fault() {
  fk_setup; fx 01 inject -y > /dev/null; a=$(wc -c < "$REC" | tr -d ' ')
  fk_setup; fx 08 inject -y > /dev/null; b=$(wc -c < "$REC" | tr -d ' ')
  assert_eq "$a" "$b"
}

# ---------- follow-up ----------
test_fault_r3_fault11_refuses_a_rule_that_is_already_shifted() {
  fk_setup; fk_set sgr 'map(if .SecurityGroupRuleId == "sgr-a1" then .FromPort = 81 | .ToPort = 81 else . end)'
  out=$(fx 11 check) && rc=0 || rc=$?; assert_nonzero $rc
  out=$(fx 11 inject -y) && rc=0 || rc=$?; assert_nonzero $rc; [ ! -e "$REC" ] || fail "record written"
}
test_fault_r3_inject_ignores_an_ambient_dry_run_flag() {
  fk_setup
  out=$(FL_DRY=1 fx 03 inject -y) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_contains "$(jq -r .new.td "$REC")" "task-definition/"
}
test_fault_r3_wording_and_docs() {
  /usr/bin/grep -q 'Fix them, or' "$LABS_DIR/fault.sh" && fail "clumsy wording"
  /usr/bin/grep -q 'legacy' "$LABS_DIR/fault.sh" && fail "restore message names the cause"
  /usr/bin/grep -qF "%{http_code} %{time_total}" "$LABS_DIR/faults/SOLUTION.md" || fail "curl without -w"
  /usr/bin/grep -q 'has its source changed' "$LABS_DIR/faults/SOLUTION.md" && fail "13 wording"
  /usr/bin/grep -q 'by number' "$LABS_DIR/../README.md" || fail "README: 04 by number"
  return 0
}

test_fault_w1_every_draw_asks_for_a_deployment_and_load() {
  fk_setup
  out=$(FAULT_ONLY=01 fxs random --days 2-6 -y); assert_contains "$out" "$RECIPE"
  assert_contains "$out" "./day02/svc.sh redeploy"; assert_contains "$out" "burst of load"
}
