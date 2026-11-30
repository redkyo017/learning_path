# Tests for tests/track.sh (Task 19). Sourced by run.sh; each test runs in a sandbox.
# Every test builds a small fixture tree (TRACK_AWS_DIR) and runs one step with --only; none of them runs run.sh, so there is no recursion.
TRACK_SH=${TRACK_SH:-$TESTS_DIR/track.sh}
TK_ID="3814""92107565"; TK_V="AbCdEfGhIjKlMnOpQrStUvWx""Yz0123456789abcd"

# tk_mk: a clean fixture: aws_devops_sre/{README.md,operator/...}; sets AWSD and exports TRACK_AWS_DIR
tk_mk() {
  AWSD=$SB/aws_devops_sre; export TRACK_AWS_DIR=$AWSD
  mkdir -p "$AWSD/operator/content" "$AWSD/operator/labs" "$AWSD/docs/superpowers"
  printf '# Top\n\nSee [the day](operator/content/day01.md) and [section](operator/content/day01.md#second-part-1).\n' > "$AWSD/README.md"
  printf '# Day 1\n\n## Second part (1)\n\ntext\n\n```sh\n[not](a-link.md)\n```\n' > "$AWSD/operator/content/day01.md"
  printf '#!/usr/bin/env bash\necho hi\n' > "$AWSD/operator/labs/ok.sh"
  unset TRACK_PLUGIN_DIR; export TRACK_EXTRA_SCAN=README.md
}
tk_run() { out=$(/bin/bash "$TRACK_SH" "$@" 2>&1) && rc=0 || rc=$?; }

test_clean_fixture_passes_links_secrets_syntax() {
  tk_mk
  tk_run --only links --only secrets --only syntax
  assert_status "$rc" 0 "$out"
  assert_contains "$out" "PASS links"; assert_contains "$out" "PASS secrets"; assert_contains "$out" "PASS syntax"
}
test_broken_link_fails() {
  tk_mk; echo '[gone](operator/content/nope.md)' >> "$AWSD/README.md"
  tk_run --only links
  assert_status "$rc" 1 "$out"; assert_contains "$out" "FAIL links"; assert_contains "$out" "nope.md"
}
test_bad_anchor_fails() {
  tk_mk; echo '[x](operator/content/day01.md#no-such-heading)' >> "$AWSD/README.md"
  tk_run --only links
  assert_status "$rc" 1 "$out"; assert_contains "$out" "no-such-heading"
}
test_link_in_docs_superpowers_is_ignored() {
  tk_mk; echo '[gone](nowhere.md)' > "$AWSD/docs/superpowers/plan.md"
  tk_run --only links
  assert_status "$rc" 0 "$out"
}
test_fake_access_key_fails() {
  tk_mk; k="AK""IA""ABCDEFGHIJKLMNOP"
  echo "key $k here" >> "$AWSD/operator/content/day01.md"
  tk_run --only secrets
  assert_status "$rc" 1 "$out"; assert_contains "$out" "FAIL secrets"; assert_contains "$out" "access key"
  assert_not_contains "$out" "$k"
}
test_real_looking_account_id_fails() {
  tk_mk; echo "account 3814""92107565 in prose" >> "$AWSD/operator/content/day01.md"
  tk_run --only secrets
  assert_status "$rc" 1 "$out"; assert_contains "$out" "account id"
}
test_placeholder_ids_and_uuids_pass() {
  tk_mk; echo "A 111111111111 B 222222222222 id 123e4567-e89b-12d3-a456-426614174000" >> "$AWSD/operator/content/day01.md"
  tk_run --only secrets
  assert_status "$rc" 0 "$out"
}
test_fixture_ids_allowed_only_under_tests() {
  tk_mk; mkdir -p "$AWSD/operator/labs/tests"; echo "stub 444444444444" > "$AWSD/operator/labs/tests/x_test.sh"
  tk_run --only secrets; assert_status "$rc" 0 "$out"
  echo "stub 444444444444" >> "$AWSD/operator/content/day01.md"
  tk_run --only secrets; assert_status "$rc" 1 "$out"
}
test_private_key_email_and_user_path_fail() {
  tk_mk
  echo "-----BEGIN RSA ""PRIVATE KEY-----" >> "$AWSD/operator/content/day01.md"
  tk_run --only secrets; assert_status "$rc" 1 "$out"; assert_contains "$out" "private key"
  tk_mk; echo "mail jane.doe""@corp-mail.io" >> "$AWSD/operator/content/day01.md"
  tk_run --only secrets; assert_status "$rc" 1 "$out"; assert_contains "$out" "email"
  tk_mk; echo "mail you@example.com ok" >> "$AWSD/operator/content/day01.md"
  tk_run --only secrets; assert_status "$rc" 0 "$out"
  tk_mk; echo "cd /Us""ers/someone/x" >> "$AWSD/operator/content/day01.md"
  tk_run --only secrets; assert_status "$rc" 1 "$out"; assert_contains "$out" "absolute"
}
test_missing_plugin_dir_is_skip_not_pass() {
  tk_mk
  tk_run --only tf-base
  assert_status "$rc" 0 "$out"; assert_contains "$out" "SKIP tf-base"; assert_not_contains "$out" "PASS tf-base"
  assert_contains "$out" "PASS WITH SKIPS"
  export TRACK_PLUGIN_DIR=$SB/does-not-exist
  tk_run --only tf-base --only tf-partner
  assert_status "$rc" 0 "$out"; assert_contains "$out" "SKIP tf-base"; assert_contains "$out" "SKIP tf-partner"; assert_contains "$out" "PASS WITH SKIPS"
}
test_plain_pass_has_no_skips() {
  tk_mk; tk_run --only links
  assert_contains "$out" "PASS"; assert_not_contains "$out" "WITH SKIPS"
}
test_syntax_error_in_script_fails() {
  tk_mk; echo 'if then fi (' > "$AWSD/operator/labs/bad.sh"
  tk_run --only syntax
  assert_status "$rc" 1 "$out"; assert_contains "$out" "bad.sh"
}
test_bad_json_fails() {
  tk_mk; echo '{"a": ' > "$AWSD/operator/labs/x.json"
  tk_run --only json
  assert_status "$rc" 1 "$out"; assert_contains "$out" "x.json"
}
test_unknown_only_is_usage_error() {
  tk_mk
  tk_run --only nonsense; assert_status "$rc" 2 "$out"; assert_contains "$out" "usage"
  tk_run --only; assert_status "$rc" 2 "$out"
  tk_run --bogus; assert_status "$rc" 2 "$out"
  tk_run --only links --only nonsense; assert_status "$rc" 2 "$out"; assert_not_contains "$out" "PASS links"
}
test_list_names_every_step() {
  tk_mk; tk_run --list
  assert_status "$rc" 0 "$out"
  local s; for s in run contract day00 day08 day09 day11 fmt tf-base tf-service tf-edge tf-xacct tf-partner links syntax json yaml secrets; do
    printf '%s\n' "$out" | /usr/bin/grep -qx "$s" || fail "--list lacks $s"
  done
}
test_aws_env_is_unset_for_steps() {
  tk_mk; export AWS_PROFILE=company AWS_ACCESS_KEY_ID=x TF_VAR_a=b
  printf '#!/usr/bin/env bash\n' > "$AWSD/operator/labs/ok.sh"
  tk_run --only syntax; assert_status "$rc" 0 "$out"
  # the script exposes its sanitized environment for this test only
  out=$(TRACK_DEBUG_ENV=1 /bin/bash "$TRACK_SH" --only syntax 2>&1)
  assert_contains "$out" "env-clean"
}

# ---- fix round 1: one test per review finding ----
# tk_stubs: stub run.sh/day.sh/contract.sh in the fixture tests dir; $1 = exit status they return
tk_stubs() {
  mkdir -p "$AWSD/operator/labs/tests" "$AWSD/operator/labs/layers"
  local s; for s in run day contract; do
    printf '#!/bin/bash\necho "%s: $* filter=${TEST_FILTER-unset} layers=${LAYERS_DIR-unset}" > "%s/%s.seen"\nexit %s\n' "$s" "$SB" "$s" "$1" > "$AWSD/operator/labs/tests/$s.sh"
  done
}
# tk_faketf: a fake terraform first on PATH. FAKE_N = number of passed tests it reports
tk_faketf() {
  mkdir -p "$SB/ftbin"
  cat > "$SB/ftbin/terraform" <<'F'
#!/bin/bash
dir=.; sub=
for a in "$@"; do case "$a" in -chdir=*) dir=${a#-chdir=} ;; -*) ;; *) [ -n "$sub" ] || sub=$a ;; esac; done
echo "$sub checkpoint=${CHECKPOINT_DISABLE-unset} cfg=${TF_CLI_CONFIG_FILE-unset}" >> "$FAKE_LOG"
case "$sub" in
  test) ls "$dir"/*.tfvars >/dev/null 2>&1 && { echo "tfvars was copied"; exit 1; }
        echo "Success! ${FAKE_N:-3} passed, 0 failed." ;;
esac
exit 0
F
  chmod +x "$SB/ftbin/terraform"; export PATH="$SB/ftbin:$PATH" FAKE_LOG="$SB/fake.log"; : > "$FAKE_LOG"
  mkdir -p "$AWSD/operator/labs/layers/base/tests" "$AWSD/operator/labs/capstone/partner" "$SB/plug"
  echo 'variable "x" {}' > "$AWSD/operator/labs/layers/base/main.tf"
  echo 'run "a" {}' > "$AWSD/operator/labs/layers/base/tests/a.tftest.hcl"
  export TRACK_PLUGIN_DIR=$SB/plug
}

test_i1_wrong_or_empty_tree_is_usage_error_not_pass() {
  tk_mk; export TRACK_AWS_DIR=$SB/nonexistent
  tk_run --only json; assert_status "$rc" 2 "$out"; assert_not_contains "$out" "PASS"
  export TRACK_AWS_DIR=$AWSD
  tk_run --only json; assert_status "$rc" 1 "$out"; assert_contains "$out" "FAIL json"
  tk_run --only yaml; assert_status "$rc" 1 "$out"
  tk_run --only fmt; assert_status "$rc" 1 "$out"
  export TRACK_EXTRA_SCAN="README.md MISSING.md"
  tk_run --only secrets; assert_status "$rc" 1 "$out"; assert_contains "$out" "MISSING.md"
}
test_i2_run_contract_day_follow_the_tree_and_fail() {
  tk_mk; tk_stubs 1
  tk_run --only run --only contract --only day03 --only day09
  assert_status "$rc" 1 "$out"
  assert_contains "$out" "FAIL run"; assert_contains "$out" "FAIL contract"; assert_contains "$out" "FAIL day03"; assert_contains "$out" "FAIL day09"
  tk_stubs 0
  tk_run --only run --only contract --only day03
  assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$SB/contract.seen")" "layers=$AWSD/operator/labs/layers"
}
test_i3_inherited_test_filter_and_layers_dir_are_dropped() {
  tk_mk; tk_stubs 0; export TEST_FILTER=zzz LAYERS_DIR=/elsewhere LAB_ENV_FILE=/x STUB_LOG=/y
  tk_run --only run --only contract
  assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$SB/run.seen")" "filter=unset"
  assert_not_contains "$(cat "$SB/contract.seen")" "/elsewhere"
}
test_i4_terraform_steps_need_real_tests_and_a_clean_env() {
  tk_mk; tk_faketf
  FAKE_N=0 tk_run --only tf-base; assert_status "$rc" 1 "$out"; assert_contains "$out" "FAIL tf-base"
  export FAKE_N=4; tk_run --only tf-base; assert_status "$rc" 0 "$out"; assert_contains "$out" "PASS tf-base"
  assert_contains "$(cat "$FAKE_LOG")" "test checkpoint=1 cfg=/dev/null"
  rm "$AWSD/operator/labs/layers/base/main.tf"; tk_run --only tf-base; assert_status "$rc" 1 "$out"
  echo 'variable "x" {}' > "$AWSD/operator/labs/layers/base/main.tf"
  echo 'x = 1' > "$AWSD/operator/labs/layers/base/terraform.tfvars"
  tk_run --only tf-base; assert_status "$rc" 0 "$out"
}
test_i5_quoted_and_other_secret_forms_fail() {
  local forms f i=0
  forms="aws_secret_access_key = \"$TK_V\"
export AWS_SECRET_ACCESS_KEY='$TK_V'
{\"SecretAccessKey\": \"$TK_V\"}
secret_key = \"$TK_V\"
aws_session_token = \"$TK_V$TK_V\"
tok gh""p_$TK_V"
  while IFS= read -r f; do
    tk_mk; i=$((i+1)); printf '%s\n' "$f" >> "$AWSD/operator/content/day01.md"
    tk_run --only secrets; assert_status "$rc" 1 "form $i: $out"
  done <<EOF2
$forms
EOF2
}
test_i6_capstone_work_dir_is_scanned() {
  tk_mk; mkdir -p "$AWSD/operator/labs/capstone/work"; echo "acct = $TK_ID" > "$AWSD/operator/labs/capstone/work/m.tf"
  tk_run --only secrets; assert_status "$rc" 1 "$out"; assert_contains "$out" "capstone/work/m.tf"
}
test_i7_unreadable_and_nul_files_fail() {
  tk_mk; echo "id 3814""92107565" > "$AWSD/operator/content/hidden.md"; chmod 000 "$AWSD/operator/content/hidden.md"
  tk_run --only secrets; chmod 644 "$AWSD/operator/content/hidden.md"
  assert_status "$rc" 1 "$out"; assert_contains "$out" "hidden.md"
  tk_mk; printf 'a\000b 3814""92107565\n' > "$AWSD/operator/content/nul.md"
  tk_run --only secrets; assert_status "$rc" 1 "$out"; assert_contains "$out" "nul.md"
}
test_i8_yaml_day09_and_missing_tools() {
  tk_mk; mkdir -p "$AWSD/operator/labs/k"; printf 'a: 1\nb: [1, 2\n' > "$AWSD/operator/labs/k/bad.yaml"
  tk_run --only yaml; assert_status "$rc" 1 "$out"; assert_contains "$out" "bad.yaml"
  printf 'a: 1\n' > "$AWSD/operator/labs/k/bad.yaml"; tk_run --only yaml; assert_status "$rc" 0 "$out"
  tk_run --only day09; assert_status "$rc" 1 "$out"; assert_contains "$out" "capstone.md"
  local b=$SB/nojq t; mkdir -p "$b"
  for t in bash sh find sort sed tr cat mktemp rm tail head perl awk tar dirname cut wc env uname grep ls cp mkdir; do [ -x "/usr/bin/$t" ] && ln -sf "/usr/bin/$t" "$b/$t"; [ -x "/bin/$t" ] && ln -sf "/bin/$t" "$b/$t"; done
  out=$(PATH=$b /bin/bash "$TRACK_SH" --only json --only fmt --only tf-base 2>&1) && rc=0 || rc=$?
  assert_status "$rc" 0 "$out"; assert_contains "$out" "SKIP json"; assert_contains "$out" "SKIP fmt"; assert_not_contains "$out" "PASS json"
}
test_m3_gitignored_files_are_not_scanned() {
  tk_mk; printf '*.tfvars\n!*.tfvars.example\nlabs/lab.env\nlabs/**/out/\n' > "$AWSD/operator/.gitignore"
  mkdir -p "$AWSD/operator/labs/out"; echo "ACCOUNT_A_ID=$TK_ID" > "$AWSD/operator/labs/lab.env"
  echo "a = $TK_ID" > "$AWSD/operator/labs/x.tfvars"; echo "a = $TK_ID" > "$AWSD/operator/labs/out/y.txt"
  tk_run --only secrets; assert_status "$rc" 0 "$out"
  echo "a = $TK_ID" > "$AWSD/operator/labs/x.tfvars.example"
  tk_run --only secrets; assert_status "$rc" 1 "$out"; assert_contains "$out" "x.tfvars.example"
}
test_m5_link_leaving_the_tree_fails() {
  tk_mk; echo x > "$SB/../outside.md"; echo '[up](../../outside.md)' >> "$AWSD/README.md"
  tk_run --only links; assert_status "$rc" 1 "$out"; assert_contains "$out" "outside"
}
test_m6_home_path_and_dashed_id_fail() {
  tk_mk; echo "cd /ho""me/someone/x" >> "$AWSD/operator/content/day01.md"
  tk_run --only secrets; assert_status "$rc" 1 "$out"
  tk_mk; echo "id 3814-9210-""7565" >> "$AWSD/operator/content/day01.md"
  tk_run --only secrets; assert_status "$rc" 1 "$out"
}
test_m8_failed_step_log_is_kept() {
  tk_mk; tk_stubs 1; mkdir -p "$AWSD/operator/labs"
  printf '#!/bin/bash\necho "FAIL x_test.sh:test_named_failure"\nexit 1\n' > "$AWSD/operator/labs/tests/run.sh"
  tk_run --only run; assert_status "$rc" 1 "$out"
  assert_contains "$out" "test_named_failure"; assert_contains "$out" "log kept: $AWSD/operator/labs/out/track-run.log"
  [ -s "$AWSD/operator/labs/out/track-run.log" ] || fail "log file missing"
}
