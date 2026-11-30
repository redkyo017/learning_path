# Task 8: tf.sh, days.sh, up.sh, down.sh, verify-teardown.sh, build-push.sh, probe.sh,
# check-live-blue.sh hardenings, aws_b_use1 and the lab.env comment fix.
# Everything runs against the stubs (aws, terraform, docker, curl): no AWS, no network.
# Sourced by run.sh; each test runs in a fresh sandbox.

YES=$'y\ny\ny\ny\ny\ny\ny\ny\ny\ny\ny\ny\ny\ny\n'
ARN_ECR=444444444444.dkr.ecr.ap-southeast-1.amazonaws.com/opslab-app

# ---------- helpers ----------
tfo() { # tfo LAYER key=value ... : (re)write the stub terraform outputs of a layer; value "null" -> null
  local layer=$1 kv j; shift
  j='{}'
  [ ! -f "$STUB_TF_OUT/$layer.json" ] || j=$(cat "$STUB_TF_OUT/$layer.json")
  for kv in "$@"; do
    j=$(printf '%s' "$j" | jq --arg k "${kv%%=*}" --arg v "${kv#*=}" '. + {($k): {value: (if $v == "null" then null else $v end)}}')
  done
  printf '%s\n' "$j" > "$STUB_TF_OUT/$layer.json"
}
tfo_after() { # outputs that appear after the layer is applied
  local layer=$1 kv j='{}'; shift
  for kv in "$@"; do
    j=$(printf '%s' "$j" | jq --arg k "${kv%%=*}" --arg v "${kv#*=}" '. + {($k): {value: $v}}')
  done
  printf '%s\n' "$j" > "$STUB_TF_OUT/$layer.after.json"
}
lc_setup() { # lc_setup [lab.env overrides...]
  write_env "$@"
  mkdir -p "$SB/layers/base" "$SB/layers/service" "$SB/layers/edge" "$SB/layers/xacct" "$SB/out" "$SB/resp" "$SB/tfout"
  OUTP=$(cd "$SB/out" && pwd -P); export LAYERS_DIR="$SB/layers" LAB_OUT_DIR="$OUTP" LAB_CAPSTONE_DIR="$SB/capstone" STUB_RESP="$SB/resp" STUB_TF_OUT="$SB/tfout"
  echo v1 > "$OUTP/image_tag"; export STUB_ECR_TAGS="v1"
  tfo base ecr_repo_url=$ARN_ECR
  resp A ap-southeast-1 route53.list-hosted-zones '{"HostedZones":[{"Id":"/hostedzone/Z0STUB","Name":"lab.example.net.","Config":{"PrivateZone":false}}]}'
}
seed() { echo '{"version":4,"resources":[{"type":"stub"}]}' > "$SB/layers/$1/terraform.tfstate"; }
resp() { printf '%s' "$4" > "$SB/resp/$1.$2.$3"; }   # resp WHICH REGION 'svc.verb' BODY
lc_run() { printf '%s' "${LC_IN-$YES}" | /bin/bash "$LABS_DIR/$1" "${@:2}" 2>&1; }
applies() { # "layer:cmd[:origin_mode] ..." for every apply/destroy, in order
  [ -f "$STUB_LOG.tf" ] || return 0
  awk '$2 == "apply" || $2 == "destroy" { m = ""; for (i = 3; i <= NF; i++) if ($i ~ /^origin_mode=/) m = ":" substr($i, 13); printf "%s:%s%s ", $1, $2, m }' "$STUB_LOG.tf"
}
tfcalls() { cat "$STUB_LOG.tf"; }
no_tf_calls() { [ ! -s "$STUB_LOG.tf" ] || fail "terraform was called: $(cat "$STUB_LOG.tf")"; }
run_script() { /bin/bash -c "source '$LABS_DIR/lib/common.sh'; $1" 2>&1; }

# ---------- common.sh fixes ----------
test_lab_env_empty_value_with_comment() {
  write_env "DOMAIN_NAME= # none yet" "STATE_DIR=" "MY_IP_CIDR=#abc"
  out=$(run_script 'load_env; echo "[$DOMAIN_NAME][$MY_IP_CIDR]"') && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$out" "[][#abc]"
}
test_aws_b_use1_guard() {
  write_env
  out=$(run_script 'load_env; aws_b_use1 ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc "unverified"
  out=$(run_script 'load_env; require_account A; aws_b_use1 ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc "A must not unlock aws_b_use1"
  out=$(run_script 'load_env; require_account B; aws_use1 ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc "B must not unlock aws_use1"
  out=$(run_script 'load_env; require_account B; aws_b_use1 ec2 describe-vpcs --region us-west-2') && rc=0 || rc=$?
  assert_nonzero $rc "region override"
  out=$(run_script 'load_env; require_account B; aws_b_use1 ec2 describe-vpcs; echo done') && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$(cat "$STUB_LOG")" "--profile lab-b --region us-east-1"
  write_env ENABLE_ACCOUNT_B=false
  out=$(run_script 'load_env; aws_b_use1 ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "disabled"
}

# ---------- days.sh ----------
day_table() { # day_table DAY  (env already loaded in a subshell)
  /bin/bash -c "source '$LABS_DIR/lib/common.sh'; source '$LABS_DIR/lib/days.sh'; load_env; day_steps $1"
}
test_days_table() {
  write_env DOMAIN_NAME=
  assert_eq "$(day_table day1)" "base"
  assert_eq "$(day_table day2)" "$(day_table day3)"
  assert_contains "$(day_table day2)" "service alb_internal=false ingress_mode=public cert_arn= deployment_strategy=ROLLING scaling_mode=none"
  assert_not_contains "$(day_table day2)" "edge"
  assert_contains "$(day_table day4)" "ingress_mode=cloudfront_prefix_list"
  assert_contains "$(day_table day4)" "edge origin_mode=public_alb enable_waf=false"
  assert_contains "$(day_table day5)" "edge origin_mode=public_alb enable_waf=true waf_mode=count"
  assert_eq "$(day_table day6)" "$(day_table day4)"
  assert_contains "$(day_table day7)" "service alb_internal=true ingress_mode=vpc_origin"
  assert_contains "$(day_table day7)" "edge origin_mode=none"
  assert_eq "$(day_table day7 | tail -1)" "xacct"
  assert_eq "$(day_table day8)" "$(day_table day7)"
  assert_eq "$(day_table day9)" "base
partner"
  write_env DOMAIN_NAME= ENABLE_ACCOUNT_B=false
  assert_eq "$(day_table day9)" "base"
  write_env
  assert_contains "$(day_table day4)" "cert_arn=@edge"
  assert_contains "$(day_table day2)" "cert_arn= "
  day_table day10 >/dev/null 2>&1 && fail "day10 must not exist" || true
}

# ---------- tf.sh ----------
test_tf_wrong_account_calls_nothing() {
  lc_setup; export STUB_ACCOUNT=999999999999
  out=$(/bin/bash "$LABS_DIR/tf.sh" base apply -auto-approve 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "999999999999"
  no_tf_calls; assert_no_mutating
  [ ! -e "$OUTP/base.tfvars.json" ] || fail "var file written for the wrong account"
}
test_tf_wrong_account_b_refused() {
  lc_setup; export STUB_ACCOUNT_B=999999999999
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; no_tf_calls
}
test_tf_var_file_from_lab_env() {
  lc_setup MY_IP_CIDR=203.0.113.9/32
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan -var enable_probe=true 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  f=$OUTP/service.tfvars.json
  assert_eq "$(jq -r '.profile_a' "$f")" lab-a
  assert_eq "$(jq -r '.account_a_id' "$f")" 444444444444
  assert_eq "$(jq -r '.profile_b' "$f")" lab-b
  assert_eq "$(jq -r '.enable_account_b' "$f")" true
  assert_eq "$(jq -r '.name_prefix' "$f")" opslab
  assert_eq "$(jq -r '.image_tag' "$f")" v1
  assert_eq "$(jq -c '.allow_cidrs' "$f")" '["203.0.113.9/32"]'
  assert_eq "$(jq -r 'has("diag_principal_arns")' "$f")" false   # only known per-layer variables
  assert_eq "$(jq -r 'has("domain_name")' "$f")" false
  assert_contains "$(tfcalls)" "service plan -var-file=$OUTP/service.tfvars.json -var enable_probe=true"
}
test_tf_b_disabled_blanks_b_variables() {
  lc_setup ENABLE_ACCOUNT_B=false
  out=$(/bin/bash "$LABS_DIR/tf.sh" xacct plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  f=$OUTP/xacct.tfvars.json
  assert_eq "$(jq -r '.enable_account_b' "$f")" false
  assert_eq "$(jq -r '.profile_b + .account_b_id' "$f")" ""
}
test_tf_ignores_ambient_terraform_and_aws_environment() {
  lc_setup
  export TF_WORKSPACE=prod TF_CLI_ARGS_apply=-target=x TF_CLI_ARGS=-lock=false \
         AWS_PROFILE=company AWS_ACCESS_KEY_ID=AKIAFAKE AWS_SECRET_ACCESS_KEY=s AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1
  out=$(/bin/bash "$LABS_DIR/tf.sh" base apply -auto-approve 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  env_log=$(cat "$STUB_LOG.tfenv")
  assert_contains "$env_log" "base apply WS=[default] VARS=[] AWS=[AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true AWS_PROFILE=lab-a ]"
  assert_not_contains "$env_log" "company"; assert_not_contains "$env_log" "AKIA"; assert_not_contains "$env_log" "prod"
  assert_eq "$(jq -r .profile_a "$OUTP/base.tfvars.json")" lab-a
}
test_tf_diag_principal_user_and_assumed_role() {
  lc_setup
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(jq -c .diag_principal_arns "$OUTP/base.tfvars.json")" '["arn:aws:iam::444444444444:user/learner"]'
  export STUB_ARN=arn:aws:sts::444444444444:assumed-role/AWSReservedSSO_Admin_ab12/me@example.net
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$(cat "$STUB_LOG")" "iam get-role --role-name AWSReservedSSO_Admin_ab12"
  assert_eq "$(jq -c .diag_principal_arns "$OUTP/base.tfvars.json")" '["arn:aws:iam::444444444444:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_Admin_ab12"]'
}
test_tf_root_caller_refused() {
  lc_setup; export STUB_ARN=arn:aws:iam::444444444444:root
  out=$(/bin/bash "$LABS_DIR/tf.sh" base apply -auto-approve 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "root"
  no_tf_calls
}
test_tf_identity_overrides_refused_before_any_call() {
  lc_setup
  for args in "-var profile_a=x" "-var=account_a_id=1" "-var region=us-east-1" "-var enable_account_b=false" "-var=name_prefix=zz" "-var-file=x.json" "-var-file x.json" "--var account_b_id=1"; do
    out=$(/bin/bash "$LABS_DIR/tf.sh" base plan $args 2>&1) && rc=0 || rc=$?
    assert_nonzero $rc "$args"
  done
  no_tf_calls
  [ ! -s "$STUB_LOG.sv" ] || fail "an override attempt reached aws"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan -var enable_probe=true -var=health_path=/healthz 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
}
test_tf_refuses_to_flip_b_off_under_b_resources() {
  lc_setup ENABLE_ACCOUNT_B=false
  seed_b base
  out=$(/bin/bash "$LABS_DIR/tf.sh" base destroy -auto-approve 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "ENABLE_ACCOUNT_B=true"
  assert_eq "$(applies)" ""
  out=$(/bin/bash "$LABS_DIR/tf.sh" base output 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"   # reading is always allowed
}
test_tf_edge_hosted_zone_lookup() {
  lc_setup
  out=$(/bin/bash "$LABS_DIR/tf.sh" edge plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(jq -r '.domain_name + "|" + .hosted_zone_id' "$OUTP/edge.tfvars.json")" "lab.example.net|Z0STUB"
  zones_a '{"HostedZones":[{"Id":"/hostedzone/ZPRIV","Name":"lab.example.net.","Config":{"PrivateZone":true}}]}'
  out=$(/bin/bash "$LABS_DIR/tf.sh" edge plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "public Route 53 hosted zone"
  write_env DOMAIN_NAME=
  out=$(/bin/bash "$LABS_DIR/tf.sh" edge plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(jq -r '.domain_name + "|" + .hosted_zone_id' "$OUTP/edge.tfvars.json")" "|"
}
test_tf_service_needs_image_tag_but_destroy_does_not() {
  lc_setup; : > "$OUTP/image_tag"; rm "$OUTP/image_tag" 2>/dev/null || true
  out=$(/bin/bash "$LABS_DIR/tf.sh" service apply -auto-approve 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "build-push.sh"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service destroy -auto-approve 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  echo 'bad tag!' > "$OUTP/image_tag"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc
}

# ---------- up.sh ----------
test_up_help_and_bad_arguments() {
  out=$(/bin/bash "$LABS_DIR/up.sh" -h 2>&1) && rc=0 || rc=$?
  assert_status $rc 0; assert_contains "$out" "usage: up.sh"
  [ ! -s "$STUB_LOG" ] || fail "help called aws"
  lc_setup
  for a in day0 day10 foo "day1 day2" ""; do
    out=$(/bin/bash "$LABS_DIR/up.sh" $a 2>&1) && rc=0 || rc=$?
    assert_nonzero $rc "'$a'"
  done
  no_tf_calls
}
test_up_day1_and_day2_order_and_variables() {
  lc_setup DOMAIN_NAME=
  out=$(lc_run up.sh day1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "base:apply "
  : > "$STUB_LOG.tf"
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "service:apply "
  line=$(/usr/bin/grep '^service apply' "$STUB_LOG.tf")
  for v in alb_internal=false ingress_mode=public cert_arn= deployment_strategy=ROLLING scaling_mode=none; do assert_contains "$line" "-var $v"; done
  assert_not_contains "$(tfcalls)" "edge"
}
test_up_day4_no_domain_order() {
  lc_setup DOMAIN_NAME=
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(applies)" "base:apply service:apply edge:apply:public_alb "
  assert_contains "$(/usr/bin/grep '^service apply' "$STUB_LOG.tf")" "ingress_mode=cloudfront_prefix_list"
}
test_up_day4_with_domain_edge_none_first_and_cert_passed() {
  lc_setup
  tfo_after edge cert_arn_regional=arn:aws:acm:ap-southeast-1:444444444444:certificate/abc
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(applies)" "base:apply edge:apply:none service:apply edge:apply:public_alb "
  assert_contains "$(/usr/bin/grep '^service apply' "$STUB_LOG.tf")" "-var cert_arn=arn:aws:acm:ap-southeast-1:444444444444:certificate/abc"
}
test_up_day5_waf_count_and_day6_removes_it() {
  lc_setup DOMAIN_NAME=
  out=$(lc_run up.sh day5) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  line=$(/usr/bin/grep '^edge apply' "$STUB_LOG.tf")
  assert_contains "$line" "-var enable_waf=true -var waf_mode=count"
  : > "$STUB_LOG.tf"
  out=$(lc_run up.sh day6) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(applies)" "edge:apply:public_alb "
  assert_contains "$(/usr/bin/grep '^edge apply' "$STUB_LOG.tf")" "-var enable_waf=false"
}
test_up_day7_replacing_alb_moves_edge_to_none_first() {
  lc_setup DOMAIN_NAME=
  tfo service prod_rule_arn=arn:rule tg_blue_arn=arn:tg-blue cluster_name=c service_name=s alb_dns_name=opslab-alb-1.ap-southeast-1.elb.amazonaws.com
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  : > "$STUB_LOG.tf"
  out=$(lc_run up.sh day7) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(applies)" "edge:apply:none service:apply xacct:apply "
  assert_contains "$(/usr/bin/grep '^service apply' "$STUB_LOG.tf")" "-var alb_internal=true -var ingress_mode=vpc_origin"
  assert_contains "$(cat "$STUB_LOG.sv")" "elbv2 describe-rules"   # the guard ran
}
test_up_day7_day8_refuse_without_account_b() {
  lc_setup ENABLE_ACCOUNT_B=false
  for d in day7 day8; do
    out=$(lc_run up.sh $d) && rc=0 || rc=$?
    assert_nonzero $rc; assert_contains "$out" "account B"
  done
  no_tf_calls
  [ ! -s "$STUB_LOG.sv" ] || fail "aws was called: $(cat "$STUB_LOG.sv")"
}
test_up_day9() {
  lc_setup ENABLE_ACCOUNT_B=false
  out=$(lc_run up.sh day9) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "base:apply "
  : > "$STUB_LOG.tf"
  write_env
  out=$(lc_run up.sh day9) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "does not exist yet"
  assert_eq "$(applies)" "base:apply "          # base was applied (B now on), then it stopped
  mkdir -p "$SB/capstone/partner"; : > "$STUB_LOG.tf"
  out=$(lc_run up.sh day9) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "partner:apply "
}
test_up_interrupted_then_rerun_resumes() {
  lc_setup DOMAIN_NAME=
  export STUB_TF_FAIL="service:apply"
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "rerun"
  assert_eq "$(applies)" "base:apply "
  unset STUB_TF_FAIL; : > "$STUB_LOG.tf"
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(applies)" "service:apply edge:apply:public_alb "
  assert_contains "$out" "base already matches"
  : > "$STUB_LOG.tf"
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" ""      # idempotent
}
test_up_confirm_refused_applies_nothing() {
  lc_setup DOMAIN_NAME=
  out=$(LC_IN=$'n\n' lc_run up.sh day2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(applies)" ""
  out=$(LC_IN= lc_run up.sh day2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(applies)" ""
}
test_up_wrong_account_refused_before_terraform() {
  lc_setup; export STUB_ACCOUNT=999999999999
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "999999999999"
  assert_not_contains "$out" "Target state"   # refused before announcing anything
  no_tf_calls; assert_no_mutating
  export STUB_ACCOUNT=444444444444 STUB_ACCOUNT_B=999999999999
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_nonzero $rc; no_tf_calls
}
test_up_guard_runs_before_service_apply_and_blocks() {
  lc_setup DOMAIN_NAME=
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "elbv2 describe-rules"   # no service state yet -> no guard
  tfo service prod_rule_arn=arn:rule tg_blue_arn=arn:tg-blue cluster_name=c service_name=s alb_dns_name=opslab-alb-1.elb
  resp A ap-southeast-1 elbv2.describe-rules '{"Rules":[{"Actions":[{"Type":"forward","ForwardConfig":{"TargetGroups":[{"TargetGroupArn":"arn:tg-blue","Weight":50},{"TargetGroupArn":"arn:tg-green","Weight":50}]}}]}]}'
  : > "$STUB_LOG.tf"
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "service guard failed"
  assert_not_contains "$(applies)" "service:apply"
}
test_up_image_tag_missing_or_not_in_ecr() {
  lc_setup DOMAIN_NAME=
  rm "$OUTP/image_tag"
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "build-push.sh"
  assert_eq "$(applies)" "base:apply "     # base is fine, the service step refuses
  echo v2 > "$OUTP/image_tag"
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "not found in"
  assert_not_contains "$(applies)" "service:apply"
}
test_up_ignores_ambient_environment() {
  lc_setup DOMAIN_NAME=
  export TF_WORKSPACE=prod AWS_PROFILE=company AWS_ACCESS_KEY_ID=AKIAFAKE
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_not_contains "$(cat "$STUB_LOG.tfenv")" "prod"
  assert_not_contains "$(cat "$STUB_LOG.tfenv")" "AKIA"
}
test_up_plan_failure_is_not_applied() {
  lc_setup DOMAIN_NAME=
  export STUB_TF_FAIL="base:plan"
  out=$(lc_run up.sh day1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(applies)" ""
}

# ---------- down.sh ----------
seed_all() { seed base; seed edge; seed service; seed xacct; }
test_down_order_no_domain() {
  lc_setup DOMAIN_NAME=; seed_all
  out=$(lc_run down.sh) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(applies)" "xacct:destroy edge:apply:none service:destroy "
  : > "$STUB_LOG.tf"; seed_all
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(applies)" "xacct:destroy edge:apply:none service:destroy edge:destroy base:destroy "
}
test_down_order_with_domain_is_the_same() {
  lc_setup; seed_all
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(applies)" "xacct:destroy edge:apply:none service:destroy edge:destroy base:destroy "
}
test_down_twice_is_safe() {
  lc_setup; seed_all
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  : > "$STUB_LOG.tf"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "already down"
  assert_eq "$(applies)" ""
}
test_down_skips_missing_layers() {
  lc_setup DOMAIN_NAME=; seed base; seed service
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(applies)" "service:destroy base:destroy "
}
test_down_confirms_once_and_refusal_destroys_nothing() {
  lc_setup; seed_all
  out=$(LC_IN=$'n\n' lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(applies)" ""
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  n=$(printf '%s' "$out" | /usr/bin/grep -c '\[y/N\]') || true
  assert_eq "$n" 1
  assert_contains "$out" "xacct"; assert_contains "$out" "base (destroy)"
}
test_down_wrong_account_refused() {
  lc_setup; seed_all; export STUB_ACCOUNT=999999999999
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; no_tf_calls; assert_no_mutating
  assert_contains "$out" "999999999999"; assert_not_contains "$out" "[y/N]"   # refused before asking anything
  export STUB_ACCOUNT=444444444444 STUB_ACCOUNT_B=999999999999
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; no_tf_calls; assert_not_contains "$out" "[y/N]"
}
test_down_interrupted_then_rerun_finishes() {
  lc_setup DOMAIN_NAME=; seed_all
  export STUB_TF_FAIL="service:destroy"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc
  assert_eq "$(applies)" "xacct:destroy edge:apply:none "
  unset STUB_TF_FAIL; : > "$STUB_LOG.tf"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "xacct: already down"
  assert_eq "$(applies)" "edge:apply:none service:destroy edge:destroy base:destroy "
}
test_down_keeps_b_flag_and_lab_env() {
  lc_setup; seed_all
  before=$(cat "$LAB_ENV_FILE")
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(cat "$LAB_ENV_FILE")" "$before"
  for l in xacct edge service base; do assert_eq "$(jq -r .enable_account_b "$OUTP/$l.tfvars.json")" true; done
}
test_down_refuses_when_b_is_off_but_state_has_b() {
  lc_setup ENABLE_ACCOUNT_B=false; seed_all
  seed_b base; seed_b service
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "ENABLE_ACCOUNT_B"
  assert_eq "$(applies)" ""
  # only the service holds B: down (no --all) must refuse before it destroys xacct
  seed base
  out=$(lc_run down.sh) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "layer 'service'"; assert_eq "$(applies)" ""
}
test_down_b_disabled_makes_no_b_calls() {
  lc_setup ENABLE_ACCOUNT_B=false DOMAIN_NAME=; seed base; seed service
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_not_contains "$(cat "$STUB_LOG.ctx")" "B|"
}
test_down_ignores_ambient_environment() {
  lc_setup DOMAIN_NAME=; seed service
  export TF_WORKSPACE=prod AWS_PROFILE=company
  out=$(lc_run down.sh) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$(cat "$STUB_LOG.tfenv")" "service destroy WS=[default] VARS=[] AWS=[AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true AWS_PROFILE=lab-a ]"
}

# ---------- verify-teardown.sh ----------
vt() { /bin/bash "$LABS_DIR/verify-teardown.sh" "$@" 2>&1; }
test_verify_clean_checks_both_accounts_and_regions() {
  lc_setup
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "CLEAN: all"
  ctx=$(cat "$STUB_LOG.ctx")
  for c in "A|ap-southeast-1|ec2 describe-nat-gateways" "A|us-east-1|ec2 describe-nat-gateways" \
           "B|ap-southeast-1|ec2 describe-nat-gateways" "B|us-east-1|ec2 describe-nat-gateways" \
           "A|us-east-1|cloudfront list-distributions" "B|us-east-1|cloudfront list-distributions" \
           "A|us-east-1|route53 list-hosted-zones" "B|us-east-1|route53 list-hosted-zones" \
           "A|us-east-1|wafv2 list-web-acls" "B|us-east-1|wafv2 list-web-acls" \
           "A|ap-southeast-1|elbv2 describe-load-balancers" "B|us-east-1|elbv2 describe-load-balancers" \
           "A|ap-southeast-1|ecs list-clusters" "A|ap-southeast-1|ec2 describe-transit-gateways" \
           "B|ap-southeast-1|vpc-lattice list-services" "A|ap-southeast-1|logs describe-log-groups" \
           "A|ap-southeast-1|s3api list-buckets" "B|ap-southeast-1|s3api list-buckets"; do
    assert_contains "$ctx" "$c"
  done
}
test_verify_logs_no_mutating_verb_and_never_runs_terraform_apply() {
  lc_setup
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_no_mutating
  [ -s "$STUB_LOG.sv" ] || fail "no calls logged: the assertion above is empty"
  assert_eq "$(applies)" ""
}
test_verify_leftover_in_us_east_1_fails_for_a_and_for_b() {
  lc_setup
  resp A us-east-1 ec2.describe-nat-gateways '{"NatGateways":[{"NatGatewayId":"nat-0a","State":"available"}]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [A/us-east-1] nat-gateway nat-0a"; assert_not_contains "$out" "CLEAN: all"
  rm "$SB/resp/"*
  resp B us-east-1 ec2.describe-addresses '{"Addresses":[{"PublicIp":"198.51.100.1","AllocationId":"eipalloc-0"}]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [B/us-east-1] elastic-ip 198.51.100.1 unattached"
}
test_verify_access_denied_in_b_fails() {
  lc_setup; export STUB_DENY="B|ap-southeast-1|ec2?describe-nat-gateways"
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"
  assert_contains "$out" "FAIL     [B/ap-southeast-1] ec2 describe-nat-gateways: the call failed"
  assert_contains "$out" "AccessDenied"; assert_contains "$out" "NOT VERIFIED"; assert_not_contains "$out" "CLEAN: all"
  export STUB_DENY="B|us-east-1|route53?list-hosted-zones"
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "route53 list-hosted-zones"
}
test_verify_unreadable_answers_fail() {
  lc_setup
  for body in '' 'not json' '[]' '{}' '{"NatGateways":"x"}' '{"NatGateways":null}' 'null'; do
    resp A ap-southeast-1 ec2.describe-nat-gateways "$body"
    out=$(vt) && rc=0 || rc=$?
    assert_status $rc 1 "'$body': $out"; assert_contains "$out" "FAIL     [A/ap-southeast-1] ec2 describe-nat-gateways"; assert_not_contains "$out" "CLEAN: all"
  done
  rm "$SB/resp/"*
  resp A us-east-1 cloudfront.list-distributions '{"DistributionList":null}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "cloudfront list-distributions"
}
test_verify_unread_page_fails() {
  lc_setup
  resp A ap-southeast-1 ecs.list-clusters '{"clusterArns":[],"nextToken":"abc"}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "more pages"
  rm "$SB/resp/"*
  resp A us-east-1 cloudfront.list-distributions '{"DistributionList":{"IsTruncated":true,"NextMarker":"m","Quantity":0}}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "more pages"
}
test_verify_follows_waf_pages() {
  lc_setup
  resp A ap-southeast-1 wafv2.list-web-acls '{"WebACLs":[],"NextMarker":"m1"}'
  resp A ap-southeast-1 wafv2.list-web-acls.m_m1 '{"WebACLs":[{"Name":"page-two-acl"}]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "waf-web-acl-regional page-two-acl"
  assert_contains "$(cat "$STUB_LOG")" "--next-marker m1"
}
test_verify_reports_untagged_billable_types() {
  lc_setup
  checks='ec2.describe-transit-gateways|{"TransitGateways":[{"TransitGatewayId":"tgw-0","State":"available"}]}|transit-gateway tgw-0
ec2.describe-vpc-endpoints|{"VpcEndpoints":[{"VpcEndpointId":"vpce-0","State":"available","VpcEndpointType":"Interface","ServiceName":"s"}]}|vpc-endpoint vpce-0
elbv2.describe-load-balancers|{"LoadBalancers":[{"LoadBalancerName":"anon","Type":"network"}]}|load-balancer anon
vpc-lattice.list-service-networks|{"items":[{"name":"sn"}]}|vpc-lattice-service-network sn
vpc-lattice.list-resource-configurations|{"items":[{"name":"rc"}]}|vpc-lattice-resource-configuration rc
wafv2.list-web-acls|{"WebACLs":[{"Name":"w"}]}|waf-web-acl-regional w
ec2.describe-network-interfaces|{"NetworkInterfaces":[{"NetworkInterfaceId":"eni-9","Association":{"PublicIp":"198.51.100.9"}}]}|public-ip 198.51.100.9
ec2.describe-instances|{"Reservations":[{"Instances":[{"InstanceId":"i-1","State":{"Name":"running"}}]}]}|ec2-instance i-1
ec2.describe-vpc-peering-connections|{"VpcPeeringConnections":[{"VpcPeeringConnectionId":"pcx-1","Status":{"Code":"active"}}]}|vpc-peering pcx-1
ec2.describe-vpc-endpoint-service-configurations|{"ServiceConfigurations":[{"ServiceId":"vpce-svc-1","ServiceState":"Available"}]}|vpc-endpoint-service vpce-svc-1
logs.describe-log-groups|{"logGroups":[{"logGroupName":"/opslab/app"}]}|log-group /opslab/app
s3api.list-buckets|{"Buckets":[{"Name":"opslab-alb-logs-1"}]}|s3-bucket opslab-alb-logs-1
route53.list-hosted-zones|{"HostedZones":[{"Name":"other.example.org.","Config":{"PrivateZone":false}}]}|route53-public-zone other.example.org.
route53.list-hosted-zones|{"HostedZones":[{"Name":"opslab.internal.","Config":{"PrivateZone":true}}]}|route53-private-zone opslab.internal.
ecs.list-clusters|{"clusterArns":["arn:aws:ecs:ap-southeast-1:444444444444:cluster/opslab-app"]}|ecs-cluster'
  while IFS='|' read -r call body want; do
    rm -f "$SB/resp/"*
    resp A any "$call" "$body"
    out=$(vt) && rc=0 || rc=$?
    assert_status $rc 1 "$call: $out"; assert_contains "$out" "$want"
  done <<EOF
$checks
EOF
  rm -f "$SB/resp/"*
  resp A ap-southeast-1 ecs.list-clusters '{"clusterArns":["arn:aws:ecs:ap-southeast-1:444444444444:cluster/unrelated"]}'
  resp A ap-southeast-1 ecs.list-tasks '{"taskArns":["arn:aws:ecs:ap-southeast-1:444444444444:task/unrelated/abc"]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "ecs-task-running"
}
test_verify_ignores_unrelated_free_things_and_reports_info() {
  lc_setup
  resp A ap-southeast-1 logs.describe-log-groups '{"logGroups":[{"logGroupName":"/aws/lambda/other"}]}'
  resp A ap-southeast-1 s3api.list-buckets '{"Buckets":[{"Name":"someone-elses"}]}'
  resp A ap-southeast-1 ecr.describe-repositories '{"repositories":[{"repositoryName":"opslab-app"}]}'
  resp A ap-southeast-1 ecr.describe-images '{"imageDetails":[{"imageDigest":"a"},{"imageDigest":"b"}]}'
  resp A us-east-1 route53.list-hosted-zones '{"HostedZones":[{"Name":"lab.example.net.","Config":{"PrivateZone":false}}]}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$out" "INFO     [A/ap-southeast-1] ecr-repository opslab-app"
  assert_contains "$out" "ecr-images 2 image(s)"
  assert_contains "$out" "holds or contains your domain"
}
test_verify_allow_edge_accepts_only_edge_leftovers() {
  lc_setup
  resp A us-east-1 cloudfront.list-distributions '{"DistributionList":{"IsTruncated":false,"Quantity":1,"Items":[{"Id":"E1","DomainName":"d.cloudfront.net","Status":"Deployed"}]}}'
  resp A us-east-1 logs.describe-log-groups '{"logGroups":[{"logGroupName":"aws-waf-logs-opslab-edge"}]}'
  resp A us-east-1 acm.list-certificates '{"CertificateSummaryList":[{"DomainName":"lab.example.net","CertificateArn":"arn:c"}]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [A/global] cloudfront-distribution E1"
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "ALLOWED"; assert_contains "$out" "CLEAN: all"
  resp A ap-southeast-1 elbv2.describe-load-balancers '{"LoadBalancers":[{"LoadBalancerName":"opslab-app","Type":"application"}]}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "load-balancer opslab-app"
  rm -f "$SB/resp/"*; resp A ap-southeast-1 ec2.describe-nat-gateways '{"NatGateways":[{"NatGatewayId":"nat-1","State":"available"}]}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"
}
test_verify_wrong_or_unreachable_account_fails_before_any_check() {
  lc_setup; export STUB_ACCOUNT=999999999999
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_not_contains "$out" "CLEAN: all"
  [ "$(/usr/bin/grep -c . "$STUB_LOG.sv")" -le 1 ] || fail "checks ran against the wrong account: $(cat "$STUB_LOG.sv")"
  unset STUB_ACCOUNT; export STUB_ACCOUNT_B=999999999999
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_not_contains "$out" "CLEAN: all"
  unset STUB_ACCOUNT_B; export STUB_STS_FAIL=1
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_not_contains "$out" "CLEAN: all"
}
test_verify_b_disabled_warns_when_b_id_is_set() {
  lc_setup ENABLE_ACCOUNT_B=false
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "account 555555555555 is NOT checked"
  assert_not_contains "$(cat "$STUB_LOG.ctx")" "B|"
  lc_setup ENABLE_ACCOUNT_B=false ACCOUNT_B_ID=222222222222
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_not_contains "$out" "WARN"
}
test_verify_b_disabled_but_base_state_has_b_fails() {
  lc_setup ENABLE_ACCOUNT_B=false
  seed_b base
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "account B"; assert_not_contains "$out" "CLEAN"
  echo 'not json' > "$SB/layers/base/terraform.tfstate"   # unreadable state is never "no B resources"
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_not_contains "$out" "CLEAN"
}
test_verify_help_and_extra_args() {
  out=$(/bin/bash "$LABS_DIR/verify-teardown.sh" -h 2>&1) && rc=0 || rc=$?
  assert_status $rc 0; [ ! -s "$STUB_LOG" ] || fail "aws called by help"
  lc_setup
  out=$(vt --nonsense) && rc=0 || rc=$?
  assert_nonzero $rc
}

# ---------- build-push.sh ----------
bp() { /bin/bash "$LABS_DIR/build-push.sh" "$@" 2>&1; }
test_build_push_success_records_tag_and_hides_password() {
  lc_setup
  out=$(bp v2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(cat "$OUTP/image_tag")" v2
  d=$(cat "$STUB_LOG.docker")
  assert_contains "$d" "docker login --username AWS --password-stdin 444444444444.dkr.ecr.ap-southeast-1.amazonaws.com"
  assert_contains "$d" "docker build --platform linux/arm64 -t $ARN_ECR:v2 "
  assert_contains "$d" "docker push $ARN_ECR:v2"
  assert_not_contains "$out" "stub-registry-password"; assert_not_contains "$d" "stub-registry-password"
  assert_not_contains "$(cat "$STUB_LOG")" "stub-registry-password"
}
test_build_push_default_tag_is_valid() {
  lc_setup; echo old > "$OUTP/image_tag"
  out=$(bp) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  t=$(cat "$OUTP/image_tag")
  case "$t" in ''|old|*[!A-Za-z0-9_.-]*) fail "bad default tag '$t'" ;; esac
}
test_build_push_refuses_existing_tag() {
  lc_setup; export STUB_ECR_TAGS="v1 v2"
  out=$(bp v2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "already exists"
  assert_not_contains "$(cat "$STUB_LOG.docker")" "docker build"; assert_not_contains "$(cat "$STUB_LOG.docker")" "docker push"
  assert_not_contains "$(cat "$STUB_LOG.docker")" "docker login"
  assert_eq "$(cat "$OUTP/image_tag")" v1
}
test_build_push_docker_not_running() {
  lc_setup; export STUB_DOCKER=down
  out=$(bp v2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "Docker is not running"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "get-login-password"
  assert_eq "$(cat "$OUTP/image_tag")" v1
}
test_build_push_failure_does_not_record_tag() {
  lc_setup; export STUB_DOCKER_FAIL=build
  out=$(bp v2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(cat "$OUTP/image_tag")" v1
  unset STUB_DOCKER_FAIL; export STUB_DOCKER_FAIL=push
  out=$(bp v2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(cat "$OUTP/image_tag")" v1
}
test_build_push_wrong_account_and_missing_base_and_bad_tag() {
  lc_setup; export STUB_ACCOUNT=999999999999
  out=$(bp v2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "999999999999"; assert_not_contains "$(cat "$STUB_LOG.docker")" "docker build"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "ecr"
  unset STUB_ACCOUNT; tfo base ecr_repo_url=null
  out=$(bp v2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "up.sh day1"
  tfo base ecr_repo_url=$ARN_ECR
  out=$(bp 'bad tag') && rc=0 || rc=$?
  assert_nonzero $rc
  export STUB_DENY="A|ap-southeast-1|ecr?describe-images"
  out=$(bp v3) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "could not check"
  assert_not_contains "$(cat "$STUB_LOG.docker")" "docker build"
}

# ---------- probe.sh ----------
pr() { /bin/bash "$LABS_DIR/probe.sh" "$@" 2>&1; }
probe_setup() {
  lc_setup
  tfo service cluster_name=opslab-app service_name=opslab-app partner_cluster=opslab-b-partner partner_service=opslab-b-partner
  resp any any ecs.list-tasks '{"taskArns":["arn:aws:ecs:ap-southeast-1:1:task/c/abc"]}'
  resp any any ec2.describe-network-interfaces '{"NetworkInterfaces":[{"NetworkInterfaceId":"eni-0stub","Association":{"PublicIp":"198.51.100.9"}}]}'
}
test_probe_a_uses_account_a_only() {
  probe_setup
  out=$(pr a partner) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" '"status":200'
  assert_contains "$(cat "$STUB_LOG.curl")" "http://198.51.100.9:8080/call/partner"
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|ap-southeast-1|ecs list-tasks"
  assert_not_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|ecs"
  assert_contains "$(cat "$STUB_LOG")" "--cluster opslab-app"
  assert_no_mutating
}
test_probe_b_uses_partner_service_in_b() {
  probe_setup
  out=$(pr b team) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|ecs list-tasks"
  assert_not_contains "$(cat "$STUB_LOG.ctx")" "A|ap-southeast-1|ecs"
  assert_contains "$(cat "$STUB_LOG")" "--cluster opslab-b-partner"
  assert_contains "$(cat "$STUB_LOG.curl")" "/call/team"
  assert_no_mutating
}
test_probe_rejections() {
  probe_setup
  for a in "x partner" "a nothing" "a http://evil" "b ../x" "a" ""; do
    out=$(pr $a) && rc=0 || rc=$?
    assert_nonzero $rc "'$a'"
  done
  [ ! -s "$STUB_LOG.curl" ] || fail "curl called on bad input"
  write_env ENABLE_ACCOUNT_B=false
  out=$(pr b partner) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "ENABLE_ACCOUNT_B"
  export STUB_ACCOUNT=999999999999; write_env
  out=$(pr a partner) && rc=0 || rc=$?
  assert_nonzero $rc; [ ! -s "$STUB_LOG.curl" ] || fail "curl called for the wrong account"
}
test_probe_failures_are_reported() {
  probe_setup; export STUB_CURL_FAIL=1
  out=$(pr a overlap) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "enable_probe"
  unset STUB_CURL_FAIL
  resp any any ecs.list-tasks '{"taskArns":[]}'
  out=$(pr a partner) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "no running task"
  tfo service cluster_name=null
  out=$(pr a partner) && rc=0 || rc=$?
  assert_nonzero $rc
}

# ---------- check-live-blue.sh hardenings ----------
clb() { /bin/bash "$LABS_DIR/layers/service/check-live-blue.sh" 2>&1; }
clb_ok_outputs() { tfo service prod_rule_arn=arn:rule tg_blue_arn=arn:tg-blue cluster_name=c service_name=s; }
test_clb_all_four_null_is_no_service_layer() {
  lc_setup
  out=$(clb) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "this state has no service layer"
  [ ! -s "$STUB_LOG.sv" ] || [ "$(/usr/bin/grep -vc 'sts' "$STUB_LOG.sv")" = 0 ] || fail "read AWS state for a missing service"
}
test_clb_partial_outputs_die() {
  lc_setup
  for pair in "prod_rule_arn" "tg_blue_arn" "cluster_name"; do
    clb_ok_outputs; tfo service "$pair=null"
    out=$(clb) && rc=0 || rc=$?
    assert_nonzero $rc "$pair null"; assert_contains "$out" "$pair"
  done
  clb_ok_outputs; tfo service service_name=null   # service never created: nothing to protect (I3)
  out=$(clb) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  clb_ok_outputs; tfo service "prod_rule_arn="
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc "empty rule string"
  clb_ok_outputs; tfo service "cluster_name="
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc "empty cluster string"
}
test_clb_happy_path_and_weights_read_last() {
  lc_setup; clb_ok_outputs
  out=$(clb) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  sv=$(cat "$STUB_LOG.sv")
  d=$(printf '%s\n' "$sv" | /usr/bin/grep -n 'ecs list-service-deployments' | cut -d: -f1 | head -1)
  w=$(printf '%s\n' "$sv" | /usr/bin/grep -n 'elbv2 describe-rules' | cut -d: -f1 | head -1)
  [ -n "$d" ] && [ -n "$w" ] && [ "$d" -lt "$w" ] || fail "deployments must be listed before weights are read (d=$d w=$w)"
}
test_clb_next_token_pending_deployments_and_bad_weights_die() {
  lc_setup; clb_ok_outputs
  resp A ap-southeast-1 ecs.list-service-deployments '{"serviceDeployments":[],"nextToken":"more"}'
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc "nextToken must not pass as no deployments"
  resp A ap-southeast-1 ecs.list-service-deployments '{"serviceDeployments":[{"x":1}]}'
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc "pending deployment"
  resp A ap-southeast-1 ecs.list-service-deployments '{"serviceDeployments":[],"nextToken":null}'
  out=$(clb) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  resp A ap-southeast-1 elbv2.describe-rules '{"Rules":[{"Actions":[{"Type":"forward","ForwardConfig":{"TargetGroups":[{"TargetGroupArn":"arn:tg-blue","Weight":90},{"TargetGroupArn":"arn:tg-green","Weight":10}]}}]}]}'
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc "bad weights"
}

# =====================================================================================
# Fix round 1 (review I1-I10, M1-M8, R38-R40). Each test was written and run red first.
# =====================================================================================
PARTNER_PROV='provider[\"registry.terraform.io/hashicorp/aws\"].partner'
seed_b() { # seed_b LAYER [module] : a state holding a managed resource on the aws.partner provider (no outputs)
  local mod=
  [ -z "${2:-}" ] || mod=",\"module\":\"module.$2\""
  mkdir -p "$SB/layers/$1"
  printf '{"version":4,"resources":[{"mode":"managed","type":"aws_lb"%s,"provider":"%s","instances":[{}]}]}\n' "$mod" "$PARTNER_PROV" > "$SB/layers/$1/terraform.tfstate"
}
seed_partner() { mkdir -p "$SB/capstone/partner"; echo '{"version":4,"resources":[{"type":"stub"}]}' > "$SB/capstone/partner/terraform.tfstate"; }
zones_a() { resp A ap-southeast-1 route53.list-hosted-zones "$1"; }   # what tf.sh sees (A, home region)

# ---- I1: B off but B resources in state ----
test_fix_i1_verify_b_off_with_b_state_is_not_clean() {
  lc_setup ENABLE_ACCOUNT_B=false DOMAIN_NAME=
  seed service; seed xacct; seed_b xacct; seed_b service tgw
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_not_contains "$out" "CLEAN for account A"; assert_contains "$out" "account B"
  rm -f "$SB/layers/xacct/terraform.tfstate" "$SB/layers/service/terraform.tfstate"
  seed_b base; out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"
  rm -f "$SB/layers/base/terraform.tfstate"; seed_partner; seed_b partner
  mkdir -p "$SB/capstone/partner"; cp "$SB/layers/partner/terraform.tfstate" "$SB/capstone/partner/terraform.tfstate"
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"
}
test_fix_i1_verify_b_off_clean_wording_and_exit_zero() {
  lc_setup ENABLE_ACCOUNT_B=false DOMAIN_NAME=
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "CLEAN for account A"; assert_contains "$out" "account B was NOT checked"
  assert_not_contains "$out" "CLEAN: all"
}
test_fix_i1_down_and_tf_refuse_on_partner_provider_state_without_outputs() {
  lc_setup ENABLE_ACCOUNT_B=false DOMAIN_NAME=
  seed_b xacct
  out=$(lc_run down.sh) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "ENABLE_ACCOUNT_B"; assert_eq "$(applies)" ""
  out=$(/bin/bash "$LABS_DIR/tf.sh" xacct destroy -auto-approve 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(applies)" ""
  rm -f "$SB/layers/xacct/terraform.tfstate"; seed service; seed_b service ecs_partner   # inside a module
  out=$(lc_run down.sh) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(applies)" ""
  rm -f "$SB/layers/service/terraform.tfstate"; seed_partner; seed_b partner; cp "$SB/layers/partner/terraform.tfstate" "$SB/capstone/partner/terraform.tfstate"
  out=$(lc_run down.sh) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(applies)" ""
}

# ---- I2: R36, no cert on the service in days 7/8 ----
test_fix_i2_day7_with_domain_has_empty_cert_and_no_cert_building() {
  lc_setup
  assert_contains "$(day_table day7)" "service alb_internal=true ingress_mode=vpc_origin cert_arn= "
  assert_not_contains "$(day_table day7)" "@edge"
  out=$(lc_run up.sh day7) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_not_contains "$(applies)" "edge:apply:none"        # no certificates are built just for day 7
  assert_contains "$(/usr/bin/grep '^service apply' "$STUB_LOG.tf")" "-var cert_arn= "
}

# ---- I3: interrupted first service apply must not deadlock ----
test_fix_i3_half_built_service_lets_up_resume() {
  lc_setup DOMAIN_NAME=; seed base; seed service
  tfo service cluster_name=c tg_blue_arn=arn:tg prod_rule_arn=null service_name=null alb_dns_name=null
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$(applies)" "service:apply"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "elbv2 describe-rules"
}
test_fix_i3_guard_messages_name_a_command() {
  lc_setup
  tfo service prod_rule_arn=null tg_blue_arn=arn:tg-blue cluster_name=c service_name=s
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "./up.sh"; assert_contains "$out" "tf.sh service"
}

# ---- I4 / R40: partner layer ----
test_fix_i4_down_destroys_partner_in_order() {
  lc_setup DOMAIN_NAME=; seed_all; seed_partner
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(applies)" "xacct:destroy partner:destroy edge:apply:none service:destroy edge:destroy base:destroy "
}
test_fix_i4_partner_only_is_not_already_down() {
  lc_setup DOMAIN_NAME=; seed_partner
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "partner:destroy "
  : > "$STUB_LOG.tf"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "already down"; assert_eq "$(applies)" ""
}

# ---- I5: down --all must not rebuild edge ----
test_fix_i5_all_without_service_skips_edge_none() {
  lc_setup DOMAIN_NAME=; seed edge; seed base
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "edge:destroy base:destroy "
  lc_setup DOMAIN_NAME=; : > "$STUB_LOG.tf"; seed edge
  out=$(lc_run down.sh) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "edge:apply:none "
}

# ---- I6: ALB replacement with xacct attached ----
test_fix_i6_alb_replacement_refused_while_xacct_exists() {
  lc_setup DOMAIN_NAME=; seed base; seed service; seed xacct
  tfo service prod_rule_arn=r tg_blue_arn=arn:tg-blue cluster_name=c service_name=s alb_dns_name=internal-opslab-1
  tfo xacct connection_id=vpce-1
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "./tf.sh xacct destroy"; assert_eq "$(applies)" ""
}
test_fix_i6_xacct_left_behind_is_warned_on_other_days() {
  lc_setup DOMAIN_NAME=; seed xacct; tfo xacct connection_id=vpce-1
  out=$(lc_run up.sh day1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "xacct"; assert_contains "$out" "still"
}

# ---- I7: subdomain inside a parent zone ----
test_fix_i7_longest_suffix_public_zone() {
  lc_setup
  zones_a '{"HostedZones":[{"Id":"/hostedzone/ZPARENT","Name":"example.net.","Config":{"PrivateZone":false}},{"Id":"/hostedzone/ZCOM","Name":"net.","Config":{"PrivateZone":false}},{"Id":"/hostedzone/ZPRIV","Name":"lab.example.net.","Config":{"PrivateZone":true}},{"Id":"/hostedzone/ZOTHER","Name":"notexample.net.","Config":{"PrivateZone":false}}]}'
  out=$(/bin/bash "$LABS_DIR/tf.sh" edge plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(jq -r .hosted_zone_id "$OUTP/edge.tfvars.json")" ZPARENT
  zones_a '{"HostedZones":[{"Id":"/hostedzone/Z1","Name":"other.org.","Config":{"PrivateZone":false}}]}'
  out=$(/bin/bash "$LABS_DIR/tf.sh" edge plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "public Route 53 hosted zone"
  zones_a '{"HostedZones":[{"Id":"/hostedzone/Z1","Name":"example.net.","Config":{"PrivateZone":false}},{"Id":"/hostedzone/Z2","Name":"example.net.","Config":{"PrivateZone":false}}]}'
  out=$(/bin/bash "$LABS_DIR/tf.sh" edge plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc
}
test_fix_i7_verify_parent_zone_is_info() {
  lc_setup
  resp A us-east-1 route53.list-hosted-zones '{"HostedZones":[{"Name":"example.net.","Config":{"PrivateZone":false}},{"Name":"unrelated.org.","Config":{"PrivateZone":false}}]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"
  assert_contains "$out" "INFO     [A/global] route53-zone example.net."
  assert_contains "$out" "LEFTOVER [A/global] route53-public-zone unrelated.org."
}

# ---- I8: state location pinned ----
test_fix_i8_workspace_and_state_arguments_refused() {
  lc_setup DOMAIN_NAME=
  mkdir -p "$SB/layers/service/.terraform"; printf 'w' > "$SB/layers/service/.terraform/environment"
  seed service
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "workspace"; assert_eq "$(applies)" ""
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "workspace"
  printf 'default' > "$SB/layers/service/.terraform/environment"
  for a in "-state=/x/o.tfstate" "-state /x/o" "-state-out=/x" "-backup=/x" "-backup /x" "-var service_state_path=/x" "-var=service_state_path=/x"; do
    out=$(/bin/bash "$LABS_DIR/tf.sh" edge plan $a 2>&1) && rc=0 || rc=$?
    assert_nonzero $rc "$a"
  done
  no_tf_calls
}
test_fix_i8_terraform_always_runs_in_default_workspace() {
  lc_setup DOMAIN_NAME=; export TF_WORKSPACE=other
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$(cat "$STUB_LOG.tfenv")" "WS=[default]"
  assert_not_contains "$(cat "$STUB_LOG.tfenv")" "other"
  : > "$STUB_LOG.tfenv"
  out=$(clb) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_not_contains "$(cat "$STUB_LOG.tfenv")" "other"; assert_contains "$(cat "$STUB_LOG.tfenv")" "WS=[default]"
}

# ---- I9: --allow-edge only for account A, never WAF ACLs or VPC origins ----
test_fix_i9_allow_edge_scope() {
  lc_setup
  resp B us-east-1 cloudfront.list-distributions '{"DistributionList":{"IsTruncated":false,"Items":[{"Id":"EB","DomainName":"x","Status":"Deployed"}]}}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [B/global] cloudfront-distribution EB"
  rm -f "$SB/resp/"*
  resp A us-east-1 wafv2.list-web-acls.CLOUDFRONT '{"WebACLs":[{"Name":"opslab-edge"}]}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [A/global] waf-web-acl-cloudfront opslab-edge"
  rm -f "$SB/resp/"*
  resp A us-east-1 cloudfront.list-vpc-origins '{"VpcOriginList":{"IsTruncated":false,"Items":[{"Id":"vo1","Name":"opslab-alb"}]}}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [A/global] cloudfront-vpc-origin vo1"
  rm -f "$SB/resp/"*
  resp B us-east-1 acm.list-certificates '{"CertificateSummaryList":[{"DomainName":"b.example","CertificateArn":"arn:b"}]}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"
}

# ---- I10: alarms, ECR, base VPC ----
test_fix_i10_alarms_ecr_vpc_are_leftovers_in_full_mode() {
  lc_setup
  resp A ap-southeast-1 cloudwatch.describe-alarms '{"MetricAlarms":[{"AlarmName":"opslab-app-5xx"},{"AlarmName":"other"}],"CompositeAlarms":[]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [A/ap-southeast-1] cloudwatch-alarm opslab-app-5xx"; assert_not_contains "$out" "alarm other"
  rm -f "$SB/resp/"*
  resp A ap-southeast-1 ecr.describe-repositories '{"repositories":[{"repositoryName":"opslab/app"}]}'
  resp A ap-southeast-1 ecr.describe-images '{"imageDetails":[{"imageDigest":"a"}]}'
  resp A ap-southeast-1 ec2.describe-vpcs '{"Vpcs":[{"VpcId":"vpc-1","Tags":[{"Key":"Name","Value":"opslab-a"}]}]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"
  assert_contains "$out" "LEFTOVER [A/ap-southeast-1] ecr-repository opslab/app"; assert_contains "$out" "ecr-images 1 image(s)"; assert_contains "$out" "LEFTOVER [A/ap-southeast-1] vpc vpc-1"
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "INFO     [A/ap-southeast-1] ecr-repository opslab/app"; assert_contains "$out" "INFO     [A/ap-southeast-1] vpc vpc-1"
}

# ---- R38: day file, local tfvars, TF_VAR ----
test_fix_r38_up_writes_day_and_tf_uses_it() {
  lc_setup DOMAIN_NAME=
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(cat "$OUTP/day")" day4
  : > "$STUB_LOG.tf"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$out" "day4"
  assert_contains "$(tfcalls)" "-var ingress_mode=cloudfront_prefix_list"
}
test_fix_r38_local_tfvars_order_and_protection() {
  lc_setup DOMAIN_NAME=; echo day4 > "$OUTP/day"
  printf 'enable_probe = true\nrate_limit = 50\n' > "$OUTP/service.local.tfvars"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan -var enable_probe=false 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "service.local.tfvars"
  line=$(/usr/bin/grep '^service plan' "$STUB_LOG.tf")
  a=${line%%-var ingress_mode*}; b=${line#*-var-file=$OUTP/service.local.tfvars}
  assert_contains "$line" "-var-file=$OUTP/service.tfvars.json -var "
  assert_contains "$b" "-var enable_probe=false"                  # explicit -var is last
  case "$line" in *"ingress_mode=cloudfront_prefix_list"*"service.local.tfvars"*"enable_probe=false") ;; *) fail "wrong order: $line" ;; esac
  printf 'profile_a = "company"\n' > "$OUTP/service.local.tfvars"
  : > "$STUB_LOG.tf"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "profile_a"; no_tf_calls
}
test_fix_r38_tf_var_environment_refused_before_any_call() {
  lc_setup DOMAIN_NAME=; export TF_VAR_enable_probe=true
  for s in "tf.sh base plan" "up.sh day1" "down.sh" "verify-teardown.sh" "build-push.sh v9" "probe.sh a partner" "layers/service/check-live-blue.sh"; do
    sc=${s%% *}; sa=; [ "$sc" = "$s" ] || sa=${s#* }
    out=$(printf 'y\n' | /bin/bash "$LABS_DIR/$sc" $sa 2>&1) && rc=0 || rc=$?
    assert_nonzero $rc "$s"; assert_contains "$out" "TF_VAR"
  done
  [ ! -s "$STUB_LOG.sv" ] || fail "aws called before TF_VAR was refused: $(cat "$STUB_LOG.sv")"
  no_tf_calls
}
test_fix_r38_plain_tfvars_in_layer_warns() {
  lc_setup DOMAIN_NAME=; echo 'enable_waf = true' > "$SB/layers/service/terraform.tfvars"; echo 'x=1' > "$SB/layers/service/z.auto.tfvars"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "terraform.tfvars"; assert_contains "$out" "z.auto.tfvars"; assert_contains "$out" "local.tfvars"
}

# ---- M1: confirm before guard, apply the plan that was shown ----
test_fix_m1_guard_after_confirm_and_saved_plan_applied() {
  lc_setup DOMAIN_NAME=
  tfo service prod_rule_arn=r tg_blue_arn=arn:tg-blue cluster_name=c service_name=s alb_dns_name=opslab
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"                               # first run: converges base and service
  printf 'enable_probe = true\n' > "$OUTP/service.local.tfvars"   # now the service plan has a change
  : > "$STUB_LOG.sv"; : > "$STUB_LOG.tf"
  out=$(LC_IN=$'n\n' lc_run up.sh day2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "not confirmed"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "elbv2 describe-rules"   # declined: the guard never ran
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$(cat "$STUB_LOG.sv")" "elbv2 describe-rules"       # confirmed: the guard ran
  assert_contains "$(/usr/bin/grep '^service plan' "$STUB_LOG.tf")" "-out=$OUTP/service.tfplan"
  assert_contains "$(/usr/bin/grep '^service apply' "$STUB_LOG.tf")" "$OUTP/service.tfplan"
  al=$(/usr/bin/grep '^service apply' "$STUB_LOG.tf"); assert_not_contains "${al%%PLAN\[*}" "-var"   # a saved plan takes no variables
}
test_fix_m1_tf_apply_of_foreign_plan_refused() {
  lc_setup DOMAIN_NAME=; : > "$SB/other.tfplan"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service apply "$SB/other.tfplan" 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; no_tf_calls
}

# ---- M3: clean environment before identity check; terraform gets no endpoint overrides ----
test_fix_m3_terraform_environment_pinned() {
  lc_setup DOMAIN_NAME=; export AWS_ENDPOINT_URL=http://evil AWS_PROFILE=company
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$(cat "$STUB_LOG.tfenv")" "base plan WS=[default] VARS=[] AWS=[AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true AWS_PROFILE=lab-a ]"
  assert_not_contains "$(cat "$STUB_LOG.tfenv")" "evil"
}

# ---- M4 probe keeps the error body ----
test_fix_m4_probe_keeps_error_body_and_ignores_proxy() {
  probe_setup
  out=$(pr a partner) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$(cat "$STUB_LOG.curl")" "--fail-with-body"; assert_contains "$(cat "$STUB_LOG.curl")" "--noproxy"
}

# ---- M5 tag shape and hint ----
test_fix_m5_tag_must_start_alphanumeric_and_failed_record_hint() {
  lc_setup
  for t in -x .x _x; do out=$(bp "$t") && rc=0 || rc=$?; assert_nonzero $rc "$t"; done
  assert_not_contains "$(cat "$STUB_LOG.docker")" "docker build"
  out=$(bp v1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "image_tag"
}

# ---- M6 wording ----
test_fix_m6_leftover_wording_says_review() {
  lc_setup
  resp A ap-southeast-1 ec2.describe-nat-gateways '{"NatGateways":[{"NatGatewayId":"nat-1","State":"available"}]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "Review"; assert_not_contains "$out" "Remove them"
}

# ---- M7 A-only paths ----
test_fix_m7_up_day4_without_account_b_makes_no_b_calls() {
  lc_setup ENABLE_ACCOUNT_B=false DOMAIN_NAME=
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "base:apply service:apply edge:apply:public_alb "
  assert_not_contains "$(cat "$STUB_LOG.ctx")" "B|"
  assert_eq "$(jq -r .enable_account_b "$OUTP/service.tfvars.json")" false
}

# ---- M8 relative out dir and prefix change ----
test_fix_m8_relative_out_dir_and_prefix_change() {
  lc_setup DOMAIN_NAME=
  mkdir -p "$SB/rel"; export LAB_OUT_DIR=rel/out
  out=$(cd "$SB" && /bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  relp=$(cd "$SB/rel/out" && pwd -P)
  assert_contains "$(tfcalls)" "-var-file=$relp/base.tfvars.json"
  export LAB_OUT_DIR="$OUTP"; seed base
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  write_env DOMAIN_NAME= NAME_PREFIX=zzz
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "NAME_PREFIX"
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "NAME_PREFIX"
}

# ---- R38 interaction: a local file must not steer up.sh's ALB / edge decisions behind its back ----
test_fix_r38_up_refuses_local_file_that_sets_decision_variables() {
  lc_setup DOMAIN_NAME=; seed base; seed service; seed edge
  tfo service prod_rule_arn=r tg_blue_arn=arn:tg-blue cluster_name=c service_name=s alb_dns_name=opslab-1.elb
  for kv in "service alb_internal = true" "service ingress_mode = \"vpc_origin\"" "service cert_arn = \"arn:x\"" "edge origin_mode = \"none\""; do
    set -- $kv; l=$1; printf '# mine\n%s\n' "${kv#* }" > "$OUTP/$l.local.tfvars"
    : > "$STUB_LOG.tf"
    out=$(lc_run up.sh day4) && rc=0 || rc=$?
    assert_nonzero $rc "$kv"; assert_contains "$out" "$l.local.tfvars"; assert_contains "$out" ":2"
    assert_eq "$(applies)" ""
    rm -f "$OUTP/$l.local.tfvars"
  done
  printf 'enable_probe = true\n' > "$OUTP/service.local.tfvars"      # other toggles stay allowed
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
}
test_fix_tf_usage_does_not_claim_values_are_forgotten() {
  out=$(/bin/bash "$LABS_DIR/tf.sh" -h 2>&1)
  assert_not_contains "$out" "NOT remembered"; assert_contains "$out" "local.tfvars"
  assert_not_contains "$(sed -n 1,20p "$LABS_DIR/tf.sh")" "Nothing is remembered"
}

# =====================================================================================
# Fix round 2 (important 1, minors 1-6). Written and run red first.
# =====================================================================================
state_with() { # state_with LAYER TYPE : state holding one managed resource of TYPE (default provider)
  mkdir -p "$SB/layers/$1"
  printf '{"version":4,"resources":[{"mode":"managed","type":"%s","provider":"provider[\\"registry.terraform.io/hashicorp/aws\\"]","instances":[{}]}]}\n' "$2" > "$SB/layers/$1/terraform.tfstate"
}
last_edge_apply() { /usr/bin/grep '^edge apply' "$STUB_LOG.tf" | tail -1; }

# ---- Important 1: down must remove the web ACL ----
test_fix2_down_after_day5_turns_waf_off_even_with_local_file() {
  lc_setup DOMAIN_NAME=
  out=$(lc_run up.sh day5) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  : > "$STUB_LOG.tf"
  out=$(lc_run down.sh) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  case "$(last_edge_apply)" in *"-var origin_mode=none -var enable_waf=false") ;; *) fail "edge apply must end with origin_mode=none then enable_waf=false: $(last_edge_apply)" ;; esac
  printf 'enable_waf = true\n' > "$OUTP/edge.local.tfvars"      # the learner's file must not win
  : > "$STUB_LOG.tf"
  out=$(lc_run down.sh) && rc=0 || rc=$?                          # second run
  assert_status $rc 0 "$out"
  case "$(last_edge_apply)" in *"-var origin_mode=none -var enable_waf=false") ;; *) fail "second run: $(last_edge_apply)" ;; esac
}

# ---- Minor 1: block comments hide lines from the greps ----
test_fix2_local_tfvars_with_block_comment_refused() {
  lc_setup DOMAIN_NAME=
  printf '/* \nprofile_a = "x"\n*/\n' > "$OUTP/service.local.tfvars"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "/*"; no_tf_calls
  seed base; seed service; seed edge
  printf '/* alb_internal = true */\n' > "$OUTP/service.local.tfvars"
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "/*"; assert_eq "$(applies)" ""
}

# ---- Minor 2: state that cannot be trusted fails closed ----
test_fix2_odd_state_files_are_not_already_down() {
  lc_setup DOMAIN_NAME=
  for odd in errored lone_backup tfstate_d multi; do
    rm -rf "$SB/layers/service"; mkdir -p "$SB/layers/service"
    case "$odd" in
      errored) echo '{}' > "$SB/layers/service/errored.tfstate" ;;
      lone_backup) echo '{"version":4,"resources":[{"mode":"managed","type":"aws_lb"}]}' > "$SB/layers/service/terraform.tfstate.backup" ;;
      tfstate_d) mkdir -p "$SB/layers/service/terraform.tfstate.d/w"; echo '{}' > "$SB/layers/service/terraform.tfstate.d/w/terraform.tfstate" ;;
      multi) printf '{"version":4,"resources":[{"type":"a"}]}\n{"version":4,"resources":[{"type":"b"}]}\n' > "$SB/layers/service/terraform.tfstate" ;;
    esac
    : > "$STUB_LOG.tf"
    out=$(lc_run down.sh --all) && rc=0 || rc=$?
    assert_nonzero $rc "$odd"; assert_not_contains "$out" "already down"; assert_eq "$(applies)" ""
    assert_not_contains "$out" "integer expression"
  done
  rm -rf "$SB/layers/service"; mkdir -p "$SB/layers/service"
  echo '{"version":4,"resources":[]}' > "$SB/layers/service/terraform.tfstate.backup"   # an EMPTY backup is fine
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  # after a normal destroy: empty terraform.tfstate plus a backup that still lists the old resources is NORMAL
  echo '{"version":4,"resources":[]}' > "$SB/layers/service/terraform.tfstate"
  echo '{"version":4,"resources":[{"mode":"managed","type":"aws_lb"}]}' > "$SB/layers/service/terraform.tfstate.backup"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "already down"
}
test_fix2_verify_b_off_fails_closed_on_odd_state() {
  lc_setup ENABLE_ACCOUNT_B=false DOMAIN_NAME=
  echo '{}' > "$SB/layers/xacct/errored.tfstate"
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_not_contains "$out" "CLEAN"
}

# ---- Minor 3: null outputs are not proof that nothing exists ----
test_fix2_clb_requires_state_without_ecs_service_to_pass() {
  lc_setup
  state_with service aws_ecs_service                          # outputs wiped by a failed destroy, service remains
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "./tf.sh service"
  tfo service cluster_name=c tg_blue_arn=arn:tg prod_rule_arn=null service_name=null
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "./tf.sh service"
  state_with service aws_lb                                  # no ECS service resource: nothing to protect
  out=$(clb) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
}
test_fix2_up_refuses_when_outputs_missing_but_state_holds_the_alb() {
  lc_setup DOMAIN_NAME=; seed base; seed edge; seed xacct; tfo xacct connection_id=vpce-1
  state_with service aws_lb
  tfo service alb_dns_name=null
  out=$(lc_run up.sh day7) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "./tf.sh service"; assert_eq "$(applies)" ""
  rm -f "$SB/layers/xacct/terraform.tfstate"                  # edge-none test (no xacct): same refusal
  out=$(lc_run up.sh day7) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "./tf.sh service"
  assert_not_contains "$(applies)" "service:apply"
}

# ---- Minor 4: saved plans are removed ----
test_fix2_saved_plans_are_removed() {
  lc_setup DOMAIN_NAME=
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(ls "$OUTP" | /usr/bin/grep -c tfplan)" 0           # applied
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(ls "$OUTP" | /usr/bin/grep -c tfplan)" 0           # nothing to apply
  printf 'enable_probe = true\n' > "$OUTP/service.local.tfvars"
  out=$(LC_IN=$'n\n' lc_run up.sh day2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(ls "$OUTP" | /usr/bin/grep -c tfplan)" 0                    # declined
  export STUB_TF_FAIL="service:apply"
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_nonzero $rc; assert_eq "$(ls "$OUTP" | /usr/bin/grep -c tfplan)" 0                    # failed
}

# ---- Minor 5: endpoint pin on the saved-plan path ----
test_fix2_saved_plan_apply_has_endpoint_pin() {
  lc_setup DOMAIN_NAME=; export AWS_ENDPOINT_URL=http://evil
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$(/usr/bin/grep '^service apply WS' "$STUB_LOG.tfenv")" "AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true"
  assert_not_contains "$(cat "$STUB_LOG.tfenv")" "evil"
}

# ---- Minor 6: wording and small gaps ----
test_fix2_texts_and_messages() {
  out=$(/bin/bash "$LABS_DIR/verify-teardown.sh" -h 2>&1)
  assert_not_contains "$out" "WAF CLOUDFRONT scope"; assert_contains "$out" "never"
  out=$(/bin/bash "$LABS_DIR/down.sh" -h 2>&1); assert_contains "$out" "partner"
  assert_contains "$(sed -n 1,12p "$LABS_DIR/down.sh")" "partner"
  assert_not_contains "$(sed -n 1,25p "$LABS_DIR/verify-teardown.sh")" "VPC, ECR) are free"
}
test_fix2_down_does_not_say_edge_already_down_before_destroying_it() {
  lc_setup DOMAIN_NAME=; seed edge; seed base
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "edge:destroy base:destroy "
  assert_not_contains "$out" "edge: already down"
}
test_fix2_base_items_in_b_are_not_allowed_by_allow_edge() {   # R43: only base VPCs in B; ECR in B still fails
  lc_setup
  resp B ap-southeast-1 ecr.describe-repositories '{"repositories":[{"repositoryName":"opslab/b"}]}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [B/ap-southeast-1] ecr-repository opslab/b"
}
test_fix2_prefix_change_checks_partner_layer() {
  lc_setup DOMAIN_NAME=
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  seed_partner; write_env DOMAIN_NAME= NAME_PREFIX=zzz
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "NAME_PREFIX"
}
test_fix2_clb_messages_name_a_command() {
  lc_setup; clb_ok_outputs
  resp A ap-southeast-1 ecs.describe-services '{"services":[{"status":"DRAINING"}],"failures":[]}'
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "./tf.sh service"
  rm -f "$SB/resp/"*
  resp A ap-southeast-1 ecs.list-service-deployments '{"serviceDeployments":[{"x":1}]}'
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "./up.sh"
}
test_fix2_tf_warns_when_day_has_no_line_for_the_layer() {
  lc_setup; echo day9 > "$OUTP/day"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "day9 has no setting for layer service"
  echo day2 > "$OUTP/day"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_not_contains "$out" "no setting for layer"
}

# =====================================================================================
# Fix round 3. Written and run red first.
# =====================================================================================
# ---- Important 1: errored.tfstate stops every tf.sh path, up.sh included ----
test_fix3_errored_state_stops_tf_and_up() {
  lc_setup DOMAIN_NAME=
  echo '{}' > "$SB/layers/base/errored.tfstate"
  out=$(lc_run up.sh day1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "errored.tfstate"; assert_eq "$(applies)" ""
  rm -f "$SB/layers/base/errored.tfstate"
  for l in service edge; do
    echo '{}' > "$SB/layers/$l/errored.tfstate"
    for c in "apply -auto-approve" plan destroy; do
      out=$(/bin/bash "$LABS_DIR/tf.sh" $l $c 2>&1) && rc=0 || rc=$?
      assert_nonzero $rc "$l $c"; assert_contains "$out" "errored.tfstate"
    done
    rm -f "$SB/layers/$l/errored.tfstate"
  done
  assert_eq "$(applies)" ""
  mkdir -p "$SB/capstone/partner"; echo '{}' > "$SB/capstone/partner/errored.tfstate"
  out=$(lc_run up.sh day9) && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$(applies)" "partner:apply"
}

# ---- Important 2 (R43): base VPCs in B are the one thing --allow-edge accepts there ----
test_fix3_allow_edge_accepts_only_base_vpcs_in_b() {
  lc_setup
  resp B ap-southeast-1 ec2.describe-vpcs '{"Vpcs":[{"VpcId":"vpc-b","Tags":[{"Key":"Name","Value":"opslab-b"}]},{"VpcId":"vpc-o","Tags":[{"Key":"Name","Value":"opslab-overlap"}]}]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [B/ap-southeast-1] vpc vpc-b"       # full mode unchanged
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "INFO     [B/ap-southeast-1] vpc vpc-b"; assert_contains "$out" "vpc-o"
  resp B ap-southeast-1 ecr.describe-repositories '{"repositories":[{"repositoryName":"opslab/b"}]}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [B/ap-southeast-1] ecr-repository opslab/b"
  rm -f "$SB/resp/"*
  resp B ap-southeast-1 ec2.describe-nat-gateways '{"NatGateways":[{"NatGatewayId":"nat-b","State":"available"}]}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"
  out=$(/bin/bash "$LABS_DIR/verify-teardown.sh" -h 2>&1); assert_contains "$out" "VPC"
}

# ---- Minor a: BOM ----
test_fix3_bom_in_local_tfvars_refused() {
  lc_setup DOMAIN_NAME=
  printf '\xef\xbb\xbfenable_probe = true\n' > "$OUTP/service.local.tfvars"
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "BOM"; no_tf_calls
  seed base; seed service; seed edge
  printf '\xef\xbb\xbfalb_internal = true\n' > "$OUTP/edge.local.tfvars"
  out=$(lc_run up.sh day4) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "BOM"
}

# ---- Minor b: partner-provider ECS service is not account A's service ----
test_fix3_layer_has_type_ignores_partner_provider() {
  lc_setup
  printf '{"version":4,"resources":[{"mode":"managed","type":"aws_ecs_service","module":"module.partner","provider":"%s","instances":[{}]}]}\n' "$PARTNER_PROV" > "$SB/layers/service/terraform.tfstate"
  out=$(clb) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  state_with service aws_ecs_service
  out=$(clb) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "./tf.sh service apply"; assert_contains "$out" "./down.sh"
}

# ---- Minor c: only the plans this run created ----
test_fix3_up_removes_only_its_own_plans() {
  lc_setup DOMAIN_NAME=
  echo keep > "$OUTP/xacct.tfplan"
  out=$(lc_run up.sh day2) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_eq "$(cat "$OUTP/xacct.tfplan")" keep
  assert_eq "$(ls "$OUTP" | /usr/bin/grep -c 'base.tfplan\|service.tfplan')" 0
}

# ---- Minor d ----
test_fix3_errored_message_and_dotfiles_in_workspace_dir() {
  lc_setup DOMAIN_NAME=
  echo '{}' > "$SB/layers/service/errored.tfstate"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "state push"; assert_contains "$out" "delete"
  rm -f "$SB/layers/service/errored.tfstate"
  mkdir -p "$SB/layers/service/terraform.tfstate.d"; : > "$SB/layers/service/terraform.tfstate.d/.DS_Store"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  mkdir -p "$SB/layers/service/terraform.tfstate.d/w"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc
}

# ---- Minor e ----
test_fix3_down_confirmation_names_the_web_acl() {
  lc_setup DOMAIN_NAME=; seed edge; seed service
  out=$(lc_run down.sh) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "web ACL"
}

# ---- Fix round 4 (R43): only <prefix>-b and <prefix>-overlap, only in B, only in ap-southeast-1 ----
vpcs_json() {  # vpcs_json NAME... : describe-vpcs answer, VpcId vpc-1, vpc-2, ...
  local n i=0 s=
  for n in "$@"; do i=$((i+1)); s="$s${s:+,}{\"VpcId\":\"vpc-$i\",\"Tags\":[{\"Key\":\"Name\",\"Value\":\"$n\"}]}"; done
  printf '{"Vpcs":[%s]}' "$s"
}
test_fix4_allow_edge_b_vpc_names_are_exact() {
  lc_setup
  for n in opslab-rogue opslab-a opslab-b2 xopslab-b opslab opslab-overlap2 OPSLAB-b-opslab 'opslab-b ' 'opslab-b\nopslab-b' 'opslab-b\n' 'opslab-x\nbase_b|vpc y'; do
    resp B ap-southeast-1 ec2.describe-vpcs "$(vpcs_json "$n")"
    out=$(vt --allow-edge) && rc=0 || rc=$?
    assert_status $rc 1 "[$n] $out"; assert_contains "$out" "LEFTOVER [B/ap-southeast-1] vpc vpc-1"; assert_not_contains "$out" "CLEAN: all"
  done
  # a rogue VPC next to the two good ones is the only leftover
  resp B ap-southeast-1 ec2.describe-vpcs "$(vpcs_json opslab-b opslab-rogue opslab-overlap)"
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "NOT CLEAN: 1 item(s)"
  assert_contains "$out" "INFO     [B/ap-southeast-1] vpc vpc-1 opslab-b"
  assert_contains "$out" "LEFTOVER [B/ap-southeast-1] vpc vpc-2 opslab-rogue"
  assert_contains "$out" "INFO     [B/ap-southeast-1] vpc vpc-3 opslab-overlap"
  # full mode still reports every one of them
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "NOT CLEAN: 3 item(s)"
}
test_fix4_allow_edge_b_vpc_home_region_only() {
  lc_setup
  for n in opslab-b opslab-overlap; do
    resp B us-east-1 ec2.describe-vpcs "$(vpcs_json "$n")"
    out=$(vt --allow-edge) && rc=0 || rc=$?
    assert_status $rc 1 "[$n] $out"; assert_contains "$out" "LEFTOVER [B/us-east-1] vpc vpc-1 $n"
  done
}
test_fix4_allow_edge_account_a_vpcs_unchanged_and_prefix_used() {
  lc_setup
  resp A ap-southeast-1 ec2.describe-vpcs "$(vpcs_json opslab-a opslab-b opslab-other)"
  resp A us-east-1 ec2.describe-vpcs "$(vpcs_json opslab-a)"
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "INFO     [A/ap-southeast-1] vpc vpc-3 opslab-other"; assert_contains "$out" "INFO     [A/us-east-1] vpc vpc-1 opslab-a"
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "NOT CLEAN: 4 item(s)"
  rm -f "$SB/resp/"*
  write_env NAME_PREFIX=mylab
  resp B ap-southeast-1 ec2.describe-vpcs "$(vpcs_json mylab-b mylab-overlap)"
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "INFO     [B/ap-southeast-1] vpc vpc-2 mylab-overlap"
}
test_fix4_allow_edge_other_b_classes_never_borrow_the_vpc_rule() {
  lc_setup   # names that look like the allowed VPCs do not make other B resources allowed
  resp B ap-southeast-1 ecr.describe-repositories '{"repositories":[{"repositoryName":"opslab-b"}]}'
  resp B ap-southeast-1 logs.describe-log-groups '{"logGroups":[{"logGroupName":"aws-waf-logs-opslab-b"}]}'
  out=$(vt --allow-edge) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "LEFTOVER [B/ap-southeast-1] ecr-repository opslab-b"
  assert_contains "$out" "LEFTOVER [B/ap-southeast-1] log-group aws-waf-logs-opslab-b"
}
test_fix4_usage_names_the_two_vpcs_and_region() {
  lc_setup
  out=$(/bin/bash "$LABS_DIR/verify-teardown.sh" -h 2>&1)
  assert_contains "$out" "<prefix>-b"; assert_contains "$out" "<prefix>-overlap"; assert_contains "$out" "ap-southeast-1"
}
test_fix4_dot_named_workspace_directories_are_not_skipped() {
  lc_setup DOMAIN_NAME=
  w="$SB/layers/service/terraform.tfstate.d"
  mkdir -p "$w"; : > "$w/.DS_Store"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"                                             # a dot file alone is fine
  mkdir "$w/.hidden"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "workspace state"           # a dot directory is a workspace
  rmdir "$w/.hidden"; mkdir "$SB/elsewhere"; ln -s "$SB/elsewhere" "$w/.link"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "workspace state"           # so is a link to a directory
}

# ---------- R46: a fault drill is active ----------
DRILL_MSG="a fault drill is active: run ./fault.sh restore first"
mk_hold() { # mk_hold file|garbage|empty|dir|link
  mkdir -p "$SB/state"
  case "$1" in
    file) echo '{"fault":"07","side":"B","handle":{},"orig":{},"new":{}}' > "$SB/state/hold.json" ;;
    garbage) printf 'not json \001' > "$SB/state/hold.json" ;;
    empty) : > "$SB/state/hold.json" ;;
    dir) mkdir "$SB/state/hold.json" ;;
    link) ln -s "$SB/nowhere" "$SB/state/hold.json" ;;
  esac
}
test_r46_up_warns_and_asks_again() {
  for kind in file garbage empty dir link; do
    lc_setup DOMAIN_NAME=; rm -rf "$SB/state"; mk_hold $kind
    out=$(LC_IN=$'n\n' lc_run up.sh day1) && rc=0 || rc=$?
    assert_nonzero $rc "$kind"; assert_contains "$out" "$DRILL_MSG"; assert_eq "$(applies)" ""
    assert_not_contains "$out" "07"; assert_not_contains "$out" "side"
    out=$(LC_IN='' lc_run up.sh day1) && rc=0 || rc=$?
    assert_nonzero $rc "EOF $kind"; assert_eq "$(applies)" ""
  done
  lc_setup DOMAIN_NAME=; rm -rf "$SB/state"; mk_hold file
  out=$(LC_IN="y"$'\n'"$YES" lc_run up.sh day1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "base:apply "
}
test_r46_up_is_quiet_without_a_drill() {
  lc_setup DOMAIN_NAME=; rm -rf "$SB/state"
  out=$(lc_run up.sh day1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_not_contains "$out" "fault drill"
}
test_r46_down_warns_and_asks_again() {
  for kind in file garbage dir link; do
    lc_setup DOMAIN_NAME=; seed_all; rm -rf "$SB/state"; mk_hold $kind
    out=$(LC_IN=$'n\n' lc_run down.sh --all) && rc=0 || rc=$?
    assert_nonzero $rc "$kind"; assert_contains "$out" "$DRILL_MSG"; assert_eq "$(applies)" ""
    out=$(LC_IN='' lc_run down.sh --all) && rc=0 || rc=$?
    assert_nonzero $rc "EOF $kind"; assert_eq "$(applies)" ""
  done
  lc_setup DOMAIN_NAME=; seed_all; rm -rf "$SB/state"; mk_hold file
  out=$(LC_IN="y"$'\n'"$YES" lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
}
test_r46_verify_only_prints_the_warning() {
  for kind in file garbage dir link; do
    lc_setup DOMAIN_NAME=; rm -rf "$SB/state"
    base=$(vt) && brc=0 || brc=$?
    mk_hold $kind
    out=$(vt) && rc=0 || rc=$?
    assert_contains "$out" "$DRILL_MSG"; assert_eq "$rc" "$brc" "verify result must not change"
    assert_not_contains "$out" "07"
  done
  assert_not_contains "$base" "fault drill"
}

# ---------- final fix wave (W1) ----------
W_OK_A='provider "aws" {
  region = var.region
  profile = var.profile_a
  allowed_account_ids = [var.account_a_id]
}'
w_learner() { # w_learner LAYER  (stdin = main.tf) : a learner root under $SB/layers (outside labs/layers)
  mkdir -p "$SB/layers/$1"; cat > "$SB/layers/$1/main.tf"
}
w_refused() { # w_refused WORD : tf.sh service plan/apply/destroy refuse before terraform runs
  local c
  for c in plan apply destroy; do
    : > "$STUB_LOG.tf"
    out=$(/bin/bash "$LABS_DIR/tf.sh" service $c 2>&1) && rc=0 || rc=$?
    assert_nonzero $rc "$c accepted: $1"; assert_contains "$out" "$1"; no_tf_calls
  done
}
w_accepted() {
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
}
w_live() { # w_live DIR [ARN] [PROVIDER] : a state with one managed resource
  mkdir -p "$1"
  jq -n --arg a "${2:-}" --arg p "${3:-provider[\"registry.terraform.io/hashicorp/aws\"]}" '{version:4,resources:[{mode:"managed",type:"aws_lb",provider:$p,instances:[{attributes:(if $a=="" then {} else {arn:$a} end)}]}]}' > "$1/terraform.tfstate"
}
test_w1_tf_exports_verified_profile_for_terraform() {
  lc_setup; export AWS_PROFILE=company
  for c in plan apply output destroy; do
    : > "$STUB_LOG.tfenv"
    out=$(/bin/bash "$LABS_DIR/tf.sh" base $c 2>&1) && rc=0 || rc=$?
    assert_status $rc 0 "$out"
    assert_contains "$(/usr/bin/grep "^base $c " "$STUB_LOG.tfenv")" "AWS_PROFILE=lab-a "
    assert_not_contains "$(cat "$STUB_LOG.tfenv")" "company"
  done
  # the saved-plan path too
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan -out="$OUTP/base.tfplan" 2>&1); : > "$STUB_LOG.tfenv"
  out=$(/bin/bash "$LABS_DIR/tf.sh" base apply "$OUTP/base.tfplan" 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$(cat "$STUB_LOG.tfenv")" "AWS_PROFILE=lab-a "
}
test_w1_up_and_down_terraform_run_with_verified_profile() {
  lc_setup DOMAIN_NAME=; export AWS_PROFILE=company
  out=$(lc_run up.sh day2) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  bad=$(/usr/bin/grep -E ' (init|plan|apply|destroy) ' "$STUB_LOG.tfenv" | /usr/bin/grep -v 'AWS_PROFILE=lab-a ' || true)
  assert_eq "$bad" ""; assert_not_contains "$(cat "$STUB_LOG.tfenv")" "company"
}
test_w1_learner_provider_without_profile_or_pin_refused() {
  lc_setup
  w_learner service <<<'provider "aws" { region = "ap-southeast-1" }'
  w_refused "profile"
  w_learner service <<<'provider "aws" {
  profile = var.profile_a
}'
  w_refused "allowed_account_ids"
  w_learner service <<<'provider aws {
  allowed_account_ids = [var.account_a_id]
}'
  w_refused "profile"
  w_learner service <<<"$W_OK_A"'
provider "aws" {
  alias = "use1"
  region = "us-east-1"
}'
  w_refused "use1"
}
test_w1_learner_provider_tricks_refused() {
  lc_setup
  # in a comment, a nested block, a heredoc or a string the words do not count
  w_learner service <<<'provider "aws" {
  # profile = var.profile_a
  // allowed_account_ids = [1]
  /* profile = 1
  allowed_account_ids = [] */
  default_tags {
    tags = {
      profile = "x"
      allowed_account_ids = "y"
    }
  }
}'
  w_refused "profile"
  w_learner service <<<'locals { x = "}" }
provider "aws" {
  region = "${var.a["b"]}} profile = 1"
  x = <<-EOT
  profile = 1
  allowed_account_ids = [2]
  EOT
}'
  w_refused "profile"
  w_learner service <<<'provider "aws" {
  profile             = null
  allowed_account_ids = [var.account_a_id]
}'
  w_refused "profile"
  w_learner service <<<'provider "aws" {
  profile             = var.profile_a
  allowed_account_ids = []
}'
  w_refused "allowed_account_ids"
  w_learner service <<<"$W_OK_A"
  mkdir -p "$SB/layers/service/mod"; echo 'provider "aws" {}' > "$SB/layers/service/mod/x.tf"
  w_refused "mod/x.tf"
  rm -r "$SB/layers/service/mod"; echo '{"provider":{"aws":{}}}' > "$SB/layers/service/p.tf.json"
  w_refused ".tf.json"
}
test_w1_learner_b_provider_must_be_called_partner() {
  lc_setup
  w_learner service <<<"$W_OK_A"'
provider "aws" {
  alias = "acctb"
  profile = var.profile_b
  allowed_account_ids = [var.account_b_id]
}'
  w_refused "partner"
}
test_w1_learner_provider_good_roots_accepted() {
  lc_setup
  w_learner service <<<"$W_OK_A"'
# provider "aws" {}
locals { s = "provider \"aws\" { }" }
provider "aws" {
  alias               = "partner"
  profile             = var.enable_account_b ? var.profile_b : null
  access_key          = var.enable_account_b ? null : "disabled"
  allowed_account_ids = var.enable_account_b ? [var.account_b_id] : null
}
provider "random" {}'
  w_accepted
  mkdir -p "$SB/layers/service/.terraform/modules"; echo 'provider "aws" {}' > "$SB/layers/service/.terraform/modules/x.tf"
  w_accepted
  for l in base service edge xacct; do cp "$LABS_DIR/layers/$l/versions.tf" "$SB/layers/$l/main.tf"; out=$(/bin/bash "$LABS_DIR/tf.sh" $l plan 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$l: $out"; done
}
test_w1_tf_refuses_lock_off() {
  lc_setup
  for a in -lock=false --lock=false -lock=0; do
    out=$(/bin/bash "$LABS_DIR/tf.sh" base plan $a 2>&1) && rc=0 || rc=$?
    assert_nonzero $rc "$a"; assert_contains "$out" "-lock"; no_tf_calls
  done
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan -lock-timeout=5s 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
}
test_w1_tf_warns_about_active_fault_and_prints_dir() {
  lc_setup
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_not_contains "$out" "fault drill"; assert_contains "$out" "dir=$SB/layers/base"
  mkdir -p "$SB/state"; echo '{}' > "$SB/state/hold.json"
  for c in plan apply destroy; do
    out=$(/bin/bash "$LABS_DIR/tf.sh" base $c 2>&1) && rc=0 || rc=$?
    assert_status $rc 0 "$out"; assert_contains "$out" "a fault drill is active"
  done
}
test_w1_name_prefix_format() {
  lc_setup
  for p in Opslab 1lab a 'ops_lab' 'abcdefghijklmnopq' 'ops lab' '-ops' 'é-lab' ''; do
    write_env "NAME_PREFIX=$p"
    out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
    assert_nonzero $rc "'$p' accepted"; assert_contains "$out" "NAME_PREFIX"; no_tf_calls
    [ ! -s "$STUB_LOG.sv" ] || fail "aws was called for '$p'"
  done
  for p in ab opslab ops-2 abcdefghijklmnop; do
    write_env "NAME_PREFIX=$p"
    out=$(run_script 'load_env; echo "[$NAME_PREFIX]"') && rc=0 || rc=$?
    assert_status $rc 0 "$out"; assert_contains "$out" "[$p]"
  done
}
test_w1_prompts_show_account_ids() {
  lc_setup DOMAIN_NAME=
  out=$(LC_IN=$'n\n' lc_run up.sh day1) || true
  assert_contains "$out" "account A 444444444444, account B 555555555555"
  seed base
  out=$(LC_IN=$'n\n' lc_run down.sh --all) || true
  assert_contains "$out" "account A 444444444444, account B 555555555555"
  write_env DOMAIN_NAME= ENABLE_ACCOUNT_B=false
  out=$(LC_IN=$'n\n' lc_run down.sh --all) || true
  assert_contains "$out" "account A 444444444444, account B off"
}
# I1
test_w1_account_a_change_with_state_refused() {
  lc_setup DOMAIN_NAME= ; out=$(lc_run up.sh day1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  write_env DOMAIN_NAME= ACCOUNT_A_ID=666666666666; export STUB_ACCOUNT=666666666666; : > "$STUB_LOG.tf"
  out=$(/bin/bash "$LABS_DIR/tf.sh" base destroy 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "444444444444"; no_tf_calls
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "444444444444"; no_tf_calls; assert_not_contains "$out" "[y/N]"
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "444444444444"; assert_contains "$out" "NOT VERIFIED"
  # nothing left in state: the change is allowed and recorded
  echo '{"version":4,"resources":[]}' > "$SB/layers/base/terraform.tfstate"
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(cat "$OUTP/account_a_id")" 666666666666
}
test_w1_account_a_change_found_from_state_arns_without_record() {
  lc_setup DOMAIN_NAME=
  w_live "$SB/layers/base" arn:aws:elasticloadbalancing:ap-southeast-1:777777777777:loadbalancer/x
  out=$(/bin/bash "$LABS_DIR/tf.sh" base destroy 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "777777777777"; no_tf_calls
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "777777777777"; no_tf_calls
  out=$(vt) && rc=0 || rc=$?; assert_status $rc 1 "$out"; assert_contains "$out" "777777777777"
  w_live "$SB/layers/base" arn:aws:elasticloadbalancing:ap-southeast-1:444444444444:loadbalancer/x
  out=$(lc_run down.sh --all) && rc=0 || rc=$?; assert_status $rc 0 "$out"
}
test_w1_account_b_change_with_partner_state_refused() {
  lc_setup DOMAIN_NAME=
  out=$(/bin/bash "$LABS_DIR/tf.sh" xacct plan 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(cat "$OUTP/account_b_id")" 555555555555
  seed_b xacct
  write_env DOMAIN_NAME= ACCOUNT_B_ID=666666666666; export STUB_ACCOUNT_B=666666666666; : > "$STUB_LOG.tf"
  out=$(/bin/bash "$LABS_DIR/tf.sh" xacct destroy 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "555555555555"; no_tf_calls
  out=$(lc_run down.sh) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "555555555555"; no_tf_calls
  out=$(vt) && rc=0 || rc=$?; assert_status $rc 1 "$out"; assert_contains "$out" "555555555555"
  # A-only state does not block a B change
  seed xacct
  out=$(/bin/bash "$LABS_DIR/tf.sh" xacct plan 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(cat "$OUTP/account_b_id")" 666666666666
}
# I2
test_w1_capstone_state_with_wrong_layers_dir_refused() {
  lc_setup DOMAIN_NAME=; seed base; w_live "$SB/capstone/work/edge"
  for c in plan apply destroy; do
    out=$(/bin/bash "$LABS_DIR/tf.sh" service $c 2>&1) && rc=0 || rc=$?
    assert_nonzero $rc; assert_contains "$out" "export LAYERS_DIR="; no_tf_calls
  done
  out=$(lc_run up.sh day9) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "export LAYERS_DIR="; no_tf_calls
  [ ! -e "$OUTP/day" ] || fail "day written"
  for a in "" --all; do out=$(lc_run down.sh $a) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "teardown.md"; no_tf_calls; done
  out=$(/bin/bash "$LABS_DIR/tf.sh" base output 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  # with the export, tf.sh works; down.sh still refuses (it passes variables a learner root does not declare)
  export LAYERS_DIR="$SB/capstone/work"; : > "$STUB_LOG.tf"
  out=$(/bin/bash "$LABS_DIR/tf.sh" edge plan 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"; assert_contains "$out" "capstone/work/edge"
  : > "$STUB_LOG.tf"
  out=$(lc_run down.sh) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "teardown.md"; no_tf_calls
  # emptied state: no refusal any more
  export LAYERS_DIR="$SB/layers"; echo '{"version":4,"resources":[]}' > "$SB/capstone/work/edge/terraform.tfstate"
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  # an unreadable capstone state is never "empty"
  echo 'x' > "$SB/capstone/work/edge/terraform.tfstate"; : > "$STUB_LOG.tf"
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?; assert_nonzero $rc; no_tf_calls
}
# I3
test_w1_verify_b_off_sees_capstone_and_reference_state() {
  lc_setup ENABLE_ACCOUNT_B=false
  w_live "$SB/capstone/work/xacct" "" "$PARTNER_PROV"
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "FAIL     [B] layer xacct"; assert_not_contains "$out" "CLEAN"
  rm -r "$SB/capstone"; mkdir -p "$SB/ref"; export LAB_REF_LAYERS_DIR="$SB/ref"
  w_live "$SB/ref/service" "" "$PARTNER_PROV"
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 1 "$out"; assert_contains "$out" "FAIL     [B] layer service"
  # the base link in capstone/work is not counted twice
  rm -r "$SB/ref"; mkdir -p "$SB/capstone/work"; ln -s "$SB/layers/base" "$SB/capstone/work/base"; seed_b base
  out=$(vt) && rc=0 || rc=$?
  assert_eq "$(printf '%s\n' "$out" | /usr/bin/grep -c 'FAIL     \[B\] layer base')" 1
}
# I4
test_w1_verify_rejected_and_failed_endpoints_are_leftovers() {
  lc_setup ENABLE_ACCOUNT_B=false
  for st in rejected failed expired deleting pendingAcceptance; do
    resp A ap-southeast-1 ec2.describe-vpc-endpoints '{"VpcEndpoints":[{"VpcEndpointId":"vpce-9","State":"'$st'","VpcEndpointType":"Interface","ServiceName":"s"}]}'
    out=$(vt) && rc=0 || rc=$?
    assert_status $rc 1 "$st: $out"; assert_contains "$out" "vpc-endpoint vpce-9"
  done
  resp A ap-southeast-1 ec2.describe-vpc-endpoints '{"VpcEndpoints":[{"VpcEndpointId":"vpce-9","State":"deleted","VpcEndpointType":"Interface","ServiceName":"s"}]}'
  out=$(vt) && rc=0 || rc=$?; assert_status $rc 0 "$out"
}
test_w1_verify_task_definition_families_are_info_only() {
  lc_setup
  resp A ap-southeast-1 ecs.list-task-definition-families '{"families":["opslab","opslab-b-partner","zzz"]}'
  out=$(vt) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "INFO     [A/ap-southeast-1] ecs-task-definition-family opslab "
  assert_not_contains "$out" "zzz"
}
# I5
test_w1_second_up_or_down_refused_while_one_runs() {
  lc_setup DOMAIN_NAME=; seed base
  mkdir "$OUTP/run.lock"; echo "up.sh day1 (pid 1)" > "$OUTP/run.lock/owner"
  for c in "up.sh day2" "down.sh --all"; do
    out=$(lc_run $c) && rc=0 || rc=$?
    assert_nonzero $rc "$c"; assert_contains "$out" "up.sh day1 (pid 1)"; assert_contains "$out" "rm -rf"; no_tf_calls
    [ -f "$OUTP/run.lock/owner" ] || fail "$c removed somebody else's lock"
  done
}
test_w1_lock_is_released_on_every_exit() {
  lc_setup DOMAIN_NAME=
  out=$(lc_run up.sh day1) && rc=0 || rc=$?; assert_status $rc 0 "$out"; [ ! -e "$OUTP/run.lock" ] || fail "kept after success"
  out=$(LC_IN=$'n\n' lc_run up.sh day2) || true; [ ! -e "$OUTP/run.lock" ] || fail "kept after a no"
  export STUB_TF_FAIL="service:plan"; out=$(lc_run up.sh day2) || true; [ ! -e "$OUTP/run.lock" ] || fail "kept after a failure"
  unset STUB_TF_FAIL
  out=$(LC_IN=$'n\n' lc_run down.sh --all) || true; [ ! -e "$OUTP/run.lock" ] || fail "down kept after a no"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?; assert_status $rc 0 "$out"; [ ! -e "$OUTP/run.lock" ] || fail "down kept after success"
}
test_w1_up_takes_the_lock_while_it_works_and_never_applies_a_changed_plan() {
  lc_setup DOMAIN_NAME=
  mv "$SB/bin/terraform" "$SB/bin/terraform.real"
  cat > "$SB/bin/terraform" <<EOT
#!/bin/bash
[ -f "$OUTP/run.lock/owner" ] && echo yes >> "$SB/locked"
"$SB/bin/terraform.real" "\$@"; rc=\$?
exit \$rc
EOT
  chmod +x "$SB/bin/terraform"
  # another terminal replaces the saved plan while up.sh waits at its prompt
  : > "$SB/o"
  ( i=0; until /usr/bin/grep -qF '[y/N]' "$SB/o" || [ $i -ge 100 ]; do sleep 0.2; i=$((i+1)); done; echo tampered >> "$OUTP/base.tfplan"; echo y ) | /bin/bash "$LABS_DIR/up.sh" day1 > "$SB/o" 2>&1 && rc=0 || rc=$?
  out=$(cat "$SB/o"); assert_nonzero $rc "$out"; assert_contains "$out" "changed"; assert_eq "$(applies)" ""
  [ -s "$SB/locked" ] || fail "no lock while terraform ran"
}
test_w1_down_service_destroy_failure_names_stuck_deployment() {
  lc_setup DOMAIN_NAME=; seed service; export STUB_TF_FAIL="service:destroy"
  out=$(lc_run down.sh) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "stop-service-deployment"
}

# ---------- round 2 (N1: the account guard must not deadlock) ----------
W2_A444=arn:aws:ec2:ap-southeast-1:444444444444:vpc/vpc-1
W2_A777=arn:aws:ec2:ap-southeast-1:777777777777:vpc/vpc-1
w2_env() { write_env DOMAIN_NAME= "$@"; }
test_w1_r2_lost_record_wrong_id_refused_everywhere_and_restored_id_tears_down() {
  lc_setup DOMAIN_NAME= ENABLE_ACCOUNT_B=false; w_live "$SB/layers/base" $W2_A444
  w2_env ENABLE_ACCOUNT_B=false ACCOUNT_A_ID=777777777777; export STUB_ACCOUNT=777777777777
  for l in service edge xacct partner; do
    mkdir -p "$SB/capstone/partner"
    out=$(/bin/bash "$LABS_DIR/tf.sh" $l plan 2>&1) && rc=0 || rc=$?
    assert_nonzero $rc "$l plan accepted"; assert_contains "$out" "444444444444"; assert_contains "$out" "$OUTP/account_a_id"; no_tf_calls
    [ ! -e "$OUTP/account_a_id" ] || fail "wrong id recorded by $l"
  done
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "ACCOUNT_A_ID=444444444444"; assert_contains "$out" "$OUTP/account_a_id"; no_tf_calls
  assert_not_contains "$out" "ACCOUNT_A_ID=777777777777"
  w2_env ENABLE_ACCOUNT_B=false; unset STUB_ACCOUNT
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "base:destroy "
  assert_eq "$(cat "$OUTP/account_a_id")" 444444444444
}
test_w1_r2_wrong_record_contradicted_by_arns_is_not_trusted() {
  lc_setup DOMAIN_NAME= ENABLE_ACCOUNT_B=false; w_live "$SB/layers/base" $W2_A444
  echo 777777777777 > "$OUTP/account_a_id"
  # right id in lab.env: nothing tells the learner to go to 777, and teardown works
  out=$(vt) && rc=0 || rc=$?; assert_not_contains "$out" "777777777777"
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  assert_eq "$(cat "$OUTP/account_a_id")" 444444444444
  # record and lab.env agree on the wrong id: the ARNs win, for a layer without state too
  echo 777777777777 > "$OUTP/account_a_id"; : > "$STUB_LOG.tf"
  w2_env ENABLE_ACCOUNT_B=false ACCOUNT_A_ID=777777777777; export STUB_ACCOUNT=777777777777
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; no_tf_calls; assert_contains "$out" "ACCOUNT_A_ID=444444444444"; assert_contains "$out" "$OUTP/account_a_id"
  assert_not_contains "$out" "ACCOUNT_A_ID=777777777777"
}
test_w1_r2_lost_record_checks_capstone_and_partner_states() {
  lc_setup DOMAIN_NAME=
  for d in capstone/work/edge capstone/partner; do
    rm -rf "$SB/capstone" "$OUTP/account_a_id" "$OUTP/account_b_id"; : > "$STUB_LOG.tf"
    w_live "$SB/$d" $W2_A777
    [ "$d" != capstone/work/edge ] || export LAYERS_DIR="$SB/capstone/work"
    mkdir -p "$LAYERS_DIR/service"
    out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
    assert_nonzero $rc "$d"; assert_contains "$out" "777777777777"; assert_contains "$out" "$OUTP/account_a_id"; no_tf_calls
    [ ! -e "$OUTP/account_a_id" ] || fail "recorded over $d"
    export LAYERS_DIR="$SB/layers"
  done
}
test_w1_r2_account_b_lost_or_wrong_record() {
  lc_setup DOMAIN_NAME=; w_live "$SB/layers/base" $W2_A444
  w_live "$SB/layers/xacct" arn:aws:ec2:ap-southeast-1:555555555555:vpc/vpc-b "$PARTNER_PROV"
  w2_env ACCOUNT_B_ID=777777777777; export STUB_ACCOUNT_B=777777777777
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "ACCOUNT_B_ID=555555555555"; assert_contains "$out" "$OUTP/account_b_id"; no_tf_calls
  [ ! -e "$OUTP/account_b_id" ] || fail "wrong B id recorded"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?; assert_nonzero $rc; assert_not_contains "$out" "ACCOUNT_B_ID=777777777777"; no_tf_calls
  w2_env; unset STUB_ACCOUNT_B; echo 777777777777 > "$OUTP/account_b_id"
  out=$(lc_run down.sh --all) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_eq "$(applies)" "xacct:destroy base:destroy "
  assert_eq "$(cat "$OUTP/account_b_id")" 555555555555
}
test_w1_r2_swapped_ids_refused_without_a_record() {
  lc_setup DOMAIN_NAME=; w_live "$SB/layers/base" $W2_A444
  w2_env ACCOUNT_A_ID=555555555555 ACCOUNT_B_ID=444444444444; export STUB_ACCOUNT=555555555555 STUB_ACCOUNT_B=444444444444
  out=$(/bin/bash "$LABS_DIR/tf.sh" service plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "ACCOUNT_A_ID=444444444444"; no_tf_calls
}
test_w1_r2_refusal_by_record_alone_names_the_file() {
  lc_setup DOMAIN_NAME=; seed base; echo 666666666666 > "$OUTP/account_a_id"
  for c in "tf.sh base plan" "down.sh --all"; do
    out=$(lc_run $c) && rc=0 || rc=$?
    assert_nonzero $rc "$c"; assert_contains "$out" "$OUTP/account_a_id"; assert_contains "$out" "666666666666"; no_tf_calls
  done
  seed_b xacct; rm "$OUTP/account_a_id"; echo 666666666666 > "$OUTP/account_b_id"
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "$OUTP/account_b_id"; no_tf_calls
}
test_w1_r2_unreadable_other_state_blocks_only_without_a_record() {
  lc_setup DOMAIN_NAME=; w_live "$SB/layers/base" $W2_A444; echo x > "$SB/layers/service/terraform.tfstate"
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?
  assert_nonzero $rc; no_tf_calls; assert_contains "$out" "service/terraform.tfstate.backup"; [ ! -e "$OUTP/account_a_id" ] || fail recorded
  echo 444444444444 > "$OUTP/account_a_id"; echo 555555555555 > "$OUTP/account_b_id"
  out=$(/bin/bash "$LABS_DIR/tf.sh" base plan 2>&1) && rc=0 || rc=$?; assert_status $rc 0 "$out"
}
test_w1_r2_lock_without_owner_text() {
  lc_setup DOMAIN_NAME=; mkdir "$OUTP/run.lock"; : > "$OUTP/run.lock/owner"
  out=$(lc_run up.sh day1) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "another up.sh or down.sh is still running"
}
