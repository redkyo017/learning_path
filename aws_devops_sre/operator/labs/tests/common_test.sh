# Tests for lib/common.sh and doctor.sh. Sourced by run.sh; functions run in a sandbox.
run_script() { # run_script <script-body>: run under /bin/bash with common.sh loaded
  /bin/bash -c "source '$LABS_DIR/lib/common.sh'; $1" 2>&1
}
run_doctor() { /bin/bash "$LABS_DIR/doctor.sh" 2>&1; }

test_missing_lab_env_message() {
  rm -f "$LAB_ENV_FILE"
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "lab.env"; assert_contains "$out" "lab.env.example"
  [ ! -s "$STUB_LOG" ] || fail "aws called without lab.env"
}
test_placeholder_ids_rejected() {
  write_env ACCOUNT_A_ID=111111111111
  out=$(run_script 'load_env; require_account A; aws_a s3 mb s3://x') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "lab.env not filled in"
  assert_not_contains "$(cat "$STUB_LOG")" "s3 mb"
}
test_placeholder_b_rejected() {
  write_env ACCOUNT_B_ID=222222222222
  out=$(run_script 'load_env; require_account B') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "lab.env not filled in"
}
test_wrong_account_no_mutation() {
  write_env; export STUB_ACCOUNT=999999999999   # terminal is on the company account
  out=$(run_script 'load_env; require_region; require_account A; aws_a s3 mb s3://x') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "999999999999"
  assert_no_mutating
  assert_contains "$(cat "$STUB_LOG")" "--profile lab-a"
}
test_right_account_proceeds_with_same_profile() {
  write_env
  out=$(run_script 'load_env; require_account A; aws_a s3 mb s3://x') && rc=0 || rc=$?
  assert_status $rc 0
  # the identity check and the mutating call use the same profile
  assert_contains "$(sed -n 1p "$STUB_LOG")" "--profile lab-a"
  assert_contains "$(sed -n 2p "$STUB_LOG")" "--profile lab-a"
  assert_contains "$(sed -n 2p "$STUB_LOG")" "s3 mb"
}
test_account_b_checked_with_profile_b() {
  write_env; export STUB_ACCOUNT_B=999999999999
  out=$(run_script 'load_env; require_account B; aws_b s3 mb s3://x') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$(cat "$STUB_LOG")" "--profile lab-b"; assert_no_mutating
}
test_b_disabled_dies_clearly() {
  write_env ENABLE_ACCOUNT_B=false
  out=$(run_script 'load_env; aws_b ec2 describe-vpcs') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "ENABLE_ACCOUNT_B=false"
  [ ! -s "$STUB_LOG" ] || fail "aws called while B disabled"
  out=$(run_script 'load_env; require_account B') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "ENABLE_ACCOUNT_B=false"
}
test_sts_failure_blocks() {
  write_env; export STUB_STS_FAIL=1
  out=$(run_script 'load_env; require_account A; aws_a s3 mb s3://x') && rc=0 || rc=$?
  assert_nonzero $rc; assert_no_mutating
}
test_region_enforced() {
  write_env REGION=us-east-1
  out=$(run_script 'load_env; require_region') && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "ap-southeast-1"
}
test_use1_uses_profile_a_and_us_east_1() {
  write_env
  run_script 'load_env; require_account A; aws_use1 acm list-certificates' >/dev/null
  assert_contains "$(cat "$STUB_LOG")" "--region us-east-1"
  assert_contains "$(cat "$STUB_LOG")" "--profile lab-a"
}
test_load_env_does_not_execute_text() {
  write_env; echo 'EVIL=$(touch '"$SB"'/pwned)' >> "$LAB_ENV_FILE"
  echo '`touch '"$SB"'/pwned2`' >> "$LAB_ENV_FILE"
  echo 'MY_IP_CIDR=$(touch '"$SB"'/pwned3)' >> "$LAB_ENV_FILE"
  run_script 'load_env' >/dev/null 2>&1 || true
  [ ! -e "$SB/pwned" ] && [ ! -e "$SB/pwned2" ] && [ ! -e "$SB/pwned3" ] || fail "lab.env text was executed"
}
test_load_env_defaults() {
  write_env STATE_DIR=; /usr/bin/grep -v '^STATE_DIR=$' "$LAB_ENV_FILE" > "$LAB_ENV_FILE.t"; mv "$LAB_ENV_FILE.t" "$LAB_ENV_FILE"
  out=$(run_script 'load_env; echo "$STATE_DIR"')
  assert_contains "$out" "$HOME/.opslab"
}
test_confirm_yes_no() {
  out=$(run_script 'echo y | confirm "go?"') && rc=0 || rc=$?; assert_status $rc 0
  out=$(run_script 'echo n | confirm "go?"') && rc=0 || rc=$?; assert_nonzero $rc
}

# ---- doctor ----
test_doctor_all_good() {
  write_env
  out=$(run_doctor) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
}
test_doctor_wrong_account_fails_no_mutation() {
  write_env; export STUB_ACCOUNT=999999999999
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "FAIL"; assert_contains "$out" "999999999999"
  assert_no_mutating
}
test_doctor_root_fails() {
  write_env; export STUB_ARN=arn:aws:iam::444444444444:root
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "root"
}
test_doctor_b_disabled_warns_exit0() {
  write_env ENABLE_ACCOUNT_B=false DOMAIN_NAME=
  out=$(run_doctor) && rc=0 || rc=$?
  assert_status $rc 0 "$out"; assert_contains "$out" "WARN"; assert_contains "$out" "ENABLE_ACCOUNT_B=false"
  assert_not_contains "$(cat "$STUB_LOG")" "--profile lab-b"
}
test_doctor_b_wrong_account_fails() {
  write_env; export STUB_ACCOUNT_B=999999999999
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "999999999999"
}
test_doctor_aws_cannot_execute() {
  write_env; export STUB_EXEC_FAIL=1
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "install arm64 CLI"
}
test_doctor_x86_aws_fails() {
  write_env
  printf '#!/bin/bash\necho "$1: Mach-O 64-bit executable x86_64"\n' > "$SB/bin/file"; chmod +x "$SB/bin/file"
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "install arm64 CLI"
}
test_doctor_universal_aws_ok() {
  write_env
  printf '#!/bin/bash\necho "$2: Mach-O universal binary with 2 architectures: [x86_64] [arm64]"\n' > "$SB/bin/file"; chmod +x "$SB/bin/file"
  out=$(run_doctor) && rc=0 || rc=$?
  assert_status $rc 0 "$out"
}
test_doctor_old_terraform_fails() {
  write_env; export STUB_TF=1.10.5
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "1.11"
}
test_doctor_docker_down_fails() {
  write_env; export STUB_DOCKER=down
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "Docker"
}
test_doctor_missing_tool_fails() {
  write_env; rm "$SB/bin/dig"
  mkdir "$SB/sys"   # system PATH without dig (real macOS has /usr/bin/dig)
  for u in env bash sed cut tr uname file grep cat dirname; do ln -s "$(command -v $u)" "$SB/sys/$u"; done
  export PATH="$SB/bin:$SB/sys"
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "dig"
}
test_doctor_no_budget_fails() {
  write_env; export STUB_BUDGET=none
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "udget"
}
test_w1_doctor_checks_budget_in_b_when_enabled() {
  write_env; export STUB_BUDGET_B=none
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "no budget found in account B"; assert_contains "$out" "./day00/create-budget.sh B EMAIL"
  export STUB_BUDGET_B=denied
  out=$(run_doctor) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "account B budget check failed"
  unset STUB_BUDGET_B
  out=$(run_doctor) && rc=0 || rc=$?; assert_status $rc 0 "$out"; assert_contains "$out" "budget exists in account B"
  assert_no_mutating
}
test_w1_doctor_does_not_ask_b_for_a_budget_when_off_or_unverified() {
  write_env ENABLE_ACCOUNT_B=false; export STUB_BUDGET_B=none
  out=$(run_doctor) && rc=0 || rc=$?; assert_status $rc 0 "$out"
  write_env; export STUB_ACCOUNT_B=999999999999; : > "$STUB_LOG.ctx"
  out=$(run_doctor) && rc=0 || rc=$?; assert_nonzero $rc; assert_contains "$out" "account B budget check skipped"
  assert_not_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|budgets"
}
test_doctor_ip_mismatch_fails() {
  write_env; export STUB_IP=198.51.100.9
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "198.51.100.9/32"
}
test_doctor_placeholder_fails() {
  write_env ACCOUNT_A_ID=111111111111
  out=$(run_doctor) && rc=0 || rc=$?
  assert_nonzero $rc; assert_contains "$out" "lab.env not filled in"
}
