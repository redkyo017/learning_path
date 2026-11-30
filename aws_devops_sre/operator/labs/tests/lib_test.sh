# Review round 1: wrapper guards, tf_out, target, env parsing, hermeticity.
run_script() { /bin/bash -c "source '$LABS_DIR/lib/common.sh'; $1" 2>&1; }
run_doctor() { /bin/bash "$LABS_DIR/doctor.sh" 2>&1; }
svlog() { cat "$STUB_LOG.sv"; }

# ---- B path (mutation: aws_b using PROFILE_A) ----
test_b_success_path_uses_profile_b() {
  write_env
  out=$(run_script 'load_env; require_account B; aws_b s3 mb s3://x') && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_contains "$(sed -n 1p "$STUB_LOG")" "--profile lab-b"
  assert_contains "$(sed -n 2p "$STUB_LOG")" "--profile lab-b"
  assert_not_contains "$(cat "$STUB_LOG")" "--profile lab-a"
}
test_b_same_account_or_profile_rejected() {
  write_env ACCOUNT_B_ID=444444444444
  out=$(run_script 'load_env; require_account B') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "identical"
  write_env PROFILE_B=lab-a
  out=$(run_script 'load_env; require_account B') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "identical"
}

# ---- wrapper guards ----
test_empty_profile_refused() {
  write_env PROFILE_A=
  out=$(run_script 'load_env; aws_a s3api list-buckets') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "PROFILE_A is empty"
  out=$(run_script 'load_env; aws_use1 acm list-certificates') && rc=0 || rc=$?
  assert_nonzero $rc
  [ ! -s "$STUB_LOG" ] || fail "aws called with empty profile"
}
test_profile_flag_refused() {
  write_env
  out=$(run_script 'load_env; require_account A; aws_a s3api list-buckets --profile company') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "--profile"
  out=$(run_script 'load_env; require_account A; aws_a s3api list-buckets --profile=company') && rc=0 || rc=$?
  assert_nonzero $rc
  assert_not_contains "$(cat "$STUB_LOG")" "company"
}
test_unverified_everything_refused_all_wrappers() {
  write_env
  for c in "aws_a ec2 describe-vpcs" "aws_a ecs list-clusters" "aws_a s3 ls" "aws_a ecr get-login-password" \
           "aws_a sts get-session-token" "aws_a secretsmanager get-secret-value --secret-id x" \
           "aws_a ssm get-parameter --name x --with-decryption" "aws_a logs start-query" "aws_a s3 mb s3://x" \
           "aws_use1 ecs list-clusters" "aws_use1 ec2 describe-vpcs" "aws_b ec2 describe-vpcs" "aws_b ecs describe-services"; do
    out=$(run_script "load_env; $c") && rc=0 || rc=$?
    assert_nonzero $rc "$c must be refused before require_account"
  done
  [ ! -s "$STUB_LOG.sv" ] || fail "an unverified call reached aws: $(svlog)"
}
test_verified_account_gates_each_wrapper() {
  write_env
  out=$(run_script 'load_env; require_account A; aws_a ec2 describe-vpcs; aws_use1 ecs list-clusters; echo done') && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" done
  assert_contains "$(cat "$STUB_LOG")" "--region us-east-1"
  : > "$STUB_LOG.sv"
  out=$(run_script 'load_env; require_account A; aws_b ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc "A verification must not unlock B"
  out=$(run_script 'load_env; require_account B; aws_a ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc "B verification must not unlock A"
  out=$(run_script 'load_env; require_account B; aws_use1 ecs list-clusters') && rc=0 || rc=$?
  assert_nonzero $rc "B verification must not unlock aws_use1 (account A)"
  out=$(run_script 'load_env; require_account B; aws_b ecs describe-services --cluster c; echo done') && rc=0 || rc=$?
  assert_contains "$out" done
}
test_verification_tied_to_current_identity() {
  write_env
  out=$(run_script 'load_env; require_account A; PROFILE_A=company; aws_a ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc "changed PROFILE_A"
  out=$(run_script 'load_env; require_account A; ACCOUNT_A_ID=999999999999; aws_a ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc "changed ACCOUNT_A_ID"
  out=$(run_script 'load_env; require_account A; REGION=us-east-1; aws_a ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc "changed REGION"
  out=$(run_script 'load_env; require_account B; PROFILE_B=company; aws_b ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc "changed PROFILE_B"
  assert_not_contains "$(svlog)" "ec2 describe-vpcs"
}
test_load_env_clears_verification() {
  write_env
  out=$(run_script 'load_env; require_account A; load_env; aws_a ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc "reload must un-verify"
  assert_not_contains "$(svlog)" "ec2 describe-vpcs"
}
test_failed_recheck_unverifies() {
  write_env
  # require_account dies on the wrong account; the EXIT trap runs in the same shell with its flag state
  out=$(run_script 'load_env; require_account A; export STUB_ACCOUNT=999999999999; trap "aws_a ec2 describe-vpcs" EXIT; require_account A') && rc=0 || rc=$?
  assert_nonzero $rc
  assert_not_contains "$(svlog)" "ec2 describe-vpcs"
}
test_identity_override_args_refused() {
  write_env
  for w in aws_a aws_use1 aws_b; do
    for arg in "--prof company" "--profil=company" "--profile=company" "--pro company" "--reg us-east-1" "--region=us-east-1" "--endpoint-url x" "--endpoint http://x" "--no-sign-request" "--no-sign"; do
      out=$(run_script "load_env; require_account A; require_account B; $w ec2 describe-vpcs $arg") && rc=0 || rc=$?
      assert_nonzero $rc "$w $arg"
    done
  done
  assert_not_contains "$(svlog)" "ec2 describe-vpcs"
}
test_unrelated_options_pass() {
  write_env
  out=$(run_script 'load_env; require_account A; aws_a ec2 describe-vpcs --priority 1 --principal x --price-class y --registry-ids 1 --filters Name=a,Values=b; echo done') && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" done
  assert_contains "$(cat "$STUB_LOG")" "--registry-ids 1"
}
test_caller_ifs_does_not_break_endpoint_unset() {
  write_env; export AWS_ENDPOINT_URL=http://evil AWS_ENDPOINT_URL_STS=http://evil-sts
  out=$(run_script 'IFS=","; load_env; require_account A; aws_a ec2 describe-vpcs') && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  assert_not_contains "$(cat "$STUB_LOG.env")" "evil"
}
test_trailing_comment_stripped() {
  write_env "PROFILE_A=lab-a # mine" "ENABLE_ACCOUNT_B=true # yes"
  out=$(run_script 'load_env; echo "[$PROFILE_A][$ENABLE_ACCOUNT_B]"') && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "[lab-a][true]"
}
test_is_mutating_call_fails_closed() {
  for c in "ecr get-login-password" "ecr get-authorization-token" "sts get-session-token" "secretsmanager get-secret-value" \
           "ssm get-parameter" "logs start-query" "s3 mb" "ec2 run-instances" "weird" ""; do
    is_mutating_call "$c" || fail "'$c' should count as mutating"
  done
  for c in "ec2 describe-vpcs" "ecs list-clusters" "s3api head-bucket" "sts get-caller-identity" "cloudwatch get-metric-data" "s3 ls" "--version"; do
    is_mutating_call "$c" && fail "'$c' should count as read" || true
  done
}
test_s3_high_level_gated() {
  write_env
  for c in "cp a b" "mv a b" "rm s3://x" "sync a b" "mb s3://x" "rb s3://x" "presign s3://x"; do
    out=$(run_script "load_env; aws_a s3 $c") && rc=0 || rc=$?
    assert_nonzero $rc "s3 $c"
  done
  [ ! -s "$STUB_LOG.sv" ] || fail "s3 mutation reached aws: $(svlog)"
}
test_subshell_verification_does_not_leak() {
  write_env; export STUB_ACCOUNT=999999999999
  out=$(run_script 'load_env; (require_account A); aws_a s3 mb s3://x') && rc=0 || rc=$?
  assert_nonzero $rc
  assert_not_contains "$(svlog)" "s3 mb"
  write_env; unset STUB_ACCOUNT
  out=$(run_script 'load_env; (require_account A); aws_a s3 mb s3://x') && rc=0 || rc=$?
  assert_nonzero $rc "verification inside a subshell must not count"
}
test_service_must_come_first() {
  write_env
  out=$(run_script 'load_env; require_account A; aws_a --profile x s3 mb s3://y') && rc=0 || rc=$?
  assert_nonzero $rc
}
test_endpoint_and_pager_neutralised() {
  write_env
  export AWS_ENDPOINT_URL=http://evil AWS_ENDPOINT_URL_STS=http://evil-sts AWS_PAGER=less
  out=$(run_script 'load_env; require_account A; aws_a s3api list-buckets') && rc=0 || rc=$?
  assert_status $rc 0 "$out"
  env=$(cat "$STUB_LOG.env")
  assert_not_contains "$env" "evil"
  assert_contains "$env" "IGNORE=true"
  assert_contains "$env" "PAGER=[]"
}
test_sts_warning_does_not_break_match() {
  write_env; export STUB_STS_WARN=1
  out=$(run_script 'load_env; require_account A; aws_a s3 mb s3://x') && rc=0 || rc=$?
  assert_status $rc 0 "$out"
}

# ---- env trust ----
test_env_cannot_fake_loaded_state() {
  rm -f "$LAB_ENV_FILE"
  export LAB_ENV_LOADED=1 ACCOUNT_A_ID=999999999999 PROFILE_A=company REGION=ap-southeast-1 ENABLE_ACCOUNT_B=false
  out=$(run_script 'require_account A; aws_a s3 mb s3://x') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "lab.env not found"
  [ ! -s "$STUB_LOG" ] || fail "aws called"
}
test_labs_dir_not_trusted_from_env() {
  mkdir -p "$SB/other"; cp "$LAB_ENV_FILE" "$SB/other/lab.env" 2>/dev/null || write_env
  cp "$LAB_ENV_FILE" "$SB/other/lab.env"
  unset LAB_ENV_FILE; export LABS_DIR="$SB/other"
  out=$(/bin/bash -c "source '$TESTS_DIR/../lib/common.sh'; echo \"\$LABS_DIR\"")
  assert_not_contains "$out" "$SB/other"
}
test_no_confirm_bypass() {
  write_env; export LAB_YES=1
  out=$(run_script 'echo n | confirm "go?"') && rc=0 || rc=$?
  assert_nonzero $rc
}

# ---- lab.env parsing ----
test_boolean_must_be_exact() {
  for v in True yes 1 "maybe # no" ""; do
    write_env "ENABLE_ACCOUNT_B=$v"
    out=$(run_script 'load_env') && rc=0 || rc=$?
    assert_nonzero $rc "ENABLE_ACCOUNT_B=$v"; assert_contains "$out" "exactly true or false"
  done
}
test_values_trimmed_and_ignored_lines_warn() {
  write_env "PROFILE_A=lab-a   " ; echo "export FOO=1" >> "$LAB_ENV_FILE"; echo "  NAME_PREFIX=ops2  " >> "$LAB_ENV_FILE"
  echo 'STATE_DIR=~foo' >> "$LAB_ENV_FILE"
  out=$(run_script 'load_env; echo "[$PROFILE_A][$NAME_PREFIX][$STATE_DIR]"')
  assert_contains "$out" "[lab-a][ops2][~foo]"
  assert_contains "$out" "ignored"
}

# ---- tf_out (real jq, fake terraform) ----
test_tf_out_values() {
  write_env; mkdir -p "$SB/layers/base"; export LAYERS_DIR="$SB/layers"
  export STUB_TF_JSON='{"vpc_a_id":{"value":"vpc-1"},"subnets":{"value":["a","b"]},"nothing":{"value":null}}'
  out=$(run_script 'tf_out base vpc_a_id'); assert_eq "$out" "vpc-1"
  out=$(run_script 'tf_out base subnets'); assert_eq "$out" '["a","b"]'
  out=$(run_script 'tf_out base nothing'); assert_eq "$out" "null"
  out=$(run_script 'tf_out base missing'); assert_eq "$out" "null"
  export STUB_TF_JSON='{}'
  out=$(run_script 'tf_out base vpc_a_id'); assert_eq "$out" "null"   # no state yet
}
test_tf_out_errors_are_errors() {
  write_env; mkdir -p "$SB/layers/base"; export LAYERS_DIR="$SB/layers"
  export STUB_TF_RC=1 STUB_TF_JSON='boom'
  out=$(run_script 'tf_out base vpc_a_id') && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$out" "null"
  unset STUB_TF_RC; export STUB_TF_JSON='not json'
  out=$(run_script 'tf_out base vpc_a_id') && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$out" "null"
  out=$(run_script 'tf_out nolayer vpc_a_id') && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$out" "null"
  rm "$SB/bin/terraform"
  out=$(run_script 'tf_out base vpc_a_id') && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$out" "null"
}

# ---- target ----
test_target_values_and_errors() {
  write_env; export FAULT_TARGETS_FILE="$SB/ft.json"
  echo '{"svc":"web","list":["a","b"],"nul":null,"off":false}' > "$FAULT_TARGETS_FILE"
  out=$(run_script 'target svc'); assert_eq "$out" "web"
  out=$(run_script 'target list'); assert_eq "$out" '["a","b"]'
  out=$(run_script 'target off'); assert_eq "$out" "false"
  out=$(run_script 'target nul') && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$out" "null"
  out=$(run_script 'target nope') && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$out" "null"
  rm "$FAULT_TARGETS_FILE"
  out=$(run_script 'target svc') && rc=0 || rc=$?
  assert_nonzero $rc
}

# ---- assert_no_mutating has teeth (mutations hidden in argument text) ----
test_assert_no_mutating_catches_hidden_mutations() {
  : > "$STUB_LOG.sv"
  aws --profile x ssm put-parameter --name n --description "my get-foo"
  ( assert_no_mutating ) 2>/dev/null && fail "ssm put-parameter with 'get-foo' in text was not flagged"
  : > "$STUB_LOG.sv"
  aws --profile x s3api create-bucket --version x
  ( assert_no_mutating ) 2>/dev/null && fail "create-bucket --version was not flagged"
  : > "$STUB_LOG.sv"
  aws --profile x ec2 describe-vpcs; aws --profile x sts get-caller-identity
  assert_no_mutating
}

# ---- doctor: no AWS use of an unverified identity ----
test_doctor_no_budget_call_on_mismatch_or_placeholder() {
  write_env; export STUB_ACCOUNT=999999999999
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$(svlog)" "budgets"; assert_contains "$out" "skipped"
  : > "$STUB_LOG.sv"; unset STUB_ACCOUNT
  write_env ACCOUNT_A_ID=111111111111 PROFILE_A=default
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$(svlog)" "budgets"
  : > "$STUB_LOG.sv"
  write_env PROFILE_A=
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_not_contains "$(svlog)" "budgets"
}
test_doctor_budget_error_is_shown() {
  write_env; export STUB_BUDGET=denied
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "AccessDeniedException"
}
test_doctor_b_same_as_a_fails() {
  write_env ACCOUNT_B_ID=444444444444
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "same account"
}
