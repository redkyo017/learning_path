# Tests for labs/day11/iac.sh. Sourced by run.sh; sandbox with stub docker, python3.13, ansible tools, npm and node, real jq.
I11=$LABS_DIR/day11/iac.sh

d11_setup() {
  export DAY11_OUT="$SB/out/day11"
  : > "$STUB_LOG.iac"
  cat > "$SB/bin/docker" <<'EOS'
#!/bin/bash
echo "docker $*" >> "${STUB_LOG}.iac"
[ "${STUB_DOCKER:-up}" = up ] || { echo "Cannot connect to the Docker daemon" >&2; exit 1; }
case "$1" in
  inspect) if [ -n "${STUB_TARGET_STOPPED:-}" ]; then echo false; exit 0; fi
           if [ -n "${STUB_TARGET_UP:-}" ] && [ ! -e "${STUB_LOG}.rmdone" ]; then echo true; exit 0; fi; echo "Error: No such object" >&2; exit 1 ;;
  exec) if [ -n "${STUB_EXEC_REAL:-}" ]; then shift 2; "$@"; exit $?; fi ;;
  rm) [ -n "${STUB_RM_FAIL:-}" ] && exit 1; : > "${STUB_LOG}.rmdone" ;;
  run) [ -n "${STUB_RUN_FAIL:-}" ] && exit 1; echo 0123456789ab ;;
esac
exit 0
EOS
  # python3.13 stub: -c checks the version (STUB_PY_OLD=1 -> too old); -m venv DIR makes a venv with stub tools
  cat > "$SB/bin/python3.13" <<'EOS'
#!/bin/bash
echo "python3.13 $*" >> "${STUB_LOG}.iac"
case "$1" in
  -c) [ -n "${STUB_PY_OLD:-}" ] && exit 1; exit 0 ;;
  -m) d=$3; mkdir -p "$d/bin"
      printf '#!/bin/bash\necho "pip $*" >> "%s.iac"\n' "$STUB_LOG" > "$d/bin/pip"
      printf '#!/bin/bash\necho "ansible-galaxy $*" >> "%s.iac"\n' "$STUB_LOG" > "$d/bin/ansible-galaxy"
      cat > "$d/bin/ansible-playbook" <<'EOP'
#!/bin/bash
echo "ansible-playbook $*" >> "$STUB_LOG.iac"
n=$(/usr/bin/grep -c '^ansible-playbook' "$STUB_LOG.iac")
c=${STUB_CHANGED_FIRST:-7}; [ "$n" -gt 1 ] && c=${STUB_CHANGED_SECOND:-0}
case "$*" in *naive*) c=2 ;; esac
echo "COLL=${ANSIBLE_COLLECTIONS_PATH:-unset}" >> "$STUB_LOG.iac"
[ -n "${STUB_FAIL_SECOND:-}" ] && [ "$n" -gt 1 ] && { echo "fatal: boom"; exit 2; }
for t in 1 2 3 4 5 6; do echo "TASK [task $t] *****"; done
if [ -z "${STUB_NO_RECAP:-}" ]; then
echo "PLAY RECAP *****"
echo "opslab-ansible-target      : ok=7    changed=$c    unreachable=0    failed=${STUB_FAILED:-0}    skipped=0    rescued=0    ignored=0"
fi
[ "${STUB_FAILED:-0}" = 0 ] || exit 2
exit 0
EOP
      chmod +x "$d/bin/"* ;;
esac
exit 0
EOS
  printf '#!/bin/bash\necho "node $*" >> "${STUB_LOG}.iac"\n[ "${1:-}" = -p ] && { echo "${STUB_NODE_MAJOR:-26}"; exit 0; }\nexit 0\n' > "$SB/bin/node"
  cat > "$SB/bin/npm" <<'EOS'
#!/bin/bash
echo "npm $* (AWS_PROFILE=${AWS_PROFILE:-unset} AWS_ACCESS_KEY_ID=${AWS_ACCESS_KEY_ID:-unset} AWS_SECRET_ACCESS_KEY=${AWS_SECRET_ACCESS_KEY:-unset} AWS_SESSION_TOKEN=${AWS_SESSION_TOKEN:-unset} AWS_REGION=${AWS_REGION:-unset} AWS_DEFAULT_REGION=${AWS_DEFAULT_REGION:-unset} CDK_DEFAULT_ACCOUNT=${CDK_DEFAULT_ACCOUNT:-unset} CDK_DEFAULT_REGION=${CDK_DEFAULT_REGION:-unset} CFG=${AWS_CONFIG_FILE:-unset} CRED=${AWS_SHARED_CREDENTIALS_FILE:-unset})" >> "${STUB_LOG}.iac"
case "$1" in
  ci) mkdir -p node_modules ;;
  run) [ -n "${STUB_SYNTH_FAIL:-}" ] && exit 1
       [ -n "${STUB_SYNTH_NOTEMPLATE:-}" ] && { echo "Resources:"; exit 0; }
       mkdir -p cdk.out
       cat > cdk.out/OpslabDay11.template.json <<'EOT'
{"Resources":{"Artifacts82DD59A1":{"Type":"AWS::S3::Bucket"},"ArtifactsPolicy6E9058CC":{"Type":"AWS::S3::BucketPolicy"},"AppLogsC5DF83A6":{"Type":"AWS::Logs::LogGroup"}}}
EOT
       echo "Resources:" ;;
esac
exit 0
EOS
  chmod +x "$SB"/bin/*
  export PYTHON=python3.13
}
i11() { out=$(/bin/bash "$I11" "$@" 2>&1) && rc=0 || rc=$?; }
ilog() { cat "$STUB_LOG.iac"; }

test_usage_without_arguments_exits_2() { d11_setup; i11; assert_status "$rc" 2 "$out"; assert_contains "$out" "Usage"; }
test_unknown_subcommand_exits_2() { d11_setup; i11 bogus; assert_status "$rc" 2 "$out"; }
test_check_fails_when_docker_is_down() { d11_setup; export STUB_DOCKER=down; i11 check; assert_nonzero "$rc"; assert_contains "$out" "Docker is not running"; }
test_check_fails_when_python_is_too_old() { d11_setup; export STUB_PY_OLD=1; i11 check; assert_nonzero "$rc"; assert_contains "$out" "Python 3.13"; }
test_check_fails_when_node_is_too_old() { d11_setup; export STUB_NODE_MAJOR=18; i11 check; assert_nonzero "$rc"; assert_contains "$out" "Node 20"; }
test_check_passes_with_everything_present() { d11_setup; i11 check; assert_status "$rc" 0 "$out"; }
test_ansible_setup_pins_versions_and_uses_a_venv_under_out() {
  d11_setup; i11 ansible-setup; assert_status "$rc" 0 "$out"
  assert_contains "$(ilog)" "python3.13 -m venv $DAY11_OUT/venv"; assert_contains "$(ilog)" "pip install -r"; assert_contains "$(ilog)" "requirements.txt"
  assert_contains "$(ilog)" "ansible-galaxy collection install -r"; assert_contains "$(ilog)" "$DAY11_OUT/collections"
  /usr/bin/grep -q '^ansible-core==2\.22\.0$' "$LABS_DIR/day11/ansible/requirements.txt" || fail "ansible-core not pinned"
  /usr/bin/grep -q 'version: 5\.4\.1' "$LABS_DIR/day11/ansible/requirements.yml" || fail "community.docker not pinned"
}
test_target_up_pins_the_image_tag_and_names_the_container() {
  d11_setup; i11 target up; assert_status "$rc" 0 "$out"
  assert_contains "$(ilog)" "docker run -d --name opslab-ansible-target"; assert_contains "$(ilog)" "python:3.13-slim-bookworm"; assert_not_contains "$(ilog)" "latest"
}
test_target_up_when_already_running_does_not_run_again() { d11_setup; export STUB_TARGET_UP=1; i11 target up; assert_status "$rc" 0 "$out"; assert_not_contains "$(ilog)" "docker run"; }
test_target_up_failure_is_reported() { d11_setup; export STUB_RUN_FAIL=1; i11 target up; assert_nonzero "$rc"; assert_contains "$out" "docker run failed"; }
test_play_refuses_without_the_venv() { d11_setup; export STUB_TARGET_UP=1; i11 play; assert_nonzero "$rc"; assert_contains "$out" "ansible-setup"; assert_not_contains "$(ilog)" "ansible-playbook"; }
test_play_refuses_without_the_target() {
  d11_setup; i11 ansible-setup; i11 play; assert_nonzero "$rc"; assert_contains "$out" "target up"; assert_not_contains "$(ilog)" "ansible-playbook"
}
test_play_passes_extra_arguments_and_the_collections_path() {
  d11_setup; i11 ansible-setup; export STUB_TARGET_UP=1; i11 play --check --diff; assert_status "$rc" 0 "$out"
  assert_contains "$(ilog)" "ansible-playbook -i"; assert_contains "$(ilog)" "site.yml --check --diff"
}
test_play_failure_is_not_swallowed() { d11_setup; i11 ansible-setup; export STUB_TARGET_UP=1 STUB_FAILED=1; i11 play; assert_nonzero "$rc"; }
test_idem_passes_when_the_second_run_changes_nothing() {
  d11_setup; i11 ansible-setup; export STUB_TARGET_UP=1; i11 idem; assert_status "$rc" 0 "$out"; assert_contains "$out" "changed=0"; assert_contains "$out" "idempotent"
}
test_idem_fails_when_the_second_run_still_changes() {
  d11_setup; i11 ansible-setup; export STUB_TARGET_UP=1 STUB_CHANGED_SECOND=1; i11 idem; assert_nonzero "$rc"; assert_contains "$out" "NOT idempotent"
}
test_idem_fails_when_a_run_fails() { d11_setup; i11 ansible-setup; export STUB_TARGET_UP=1 STUB_FAILED=1; i11 idem; assert_nonzero "$rc"; }
test_naive_runs_the_naive_playbook() { d11_setup; i11 ansible-setup; export STUB_TARGET_UP=1; i11 naive; assert_status "$rc" 0 "$out"; assert_contains "$(ilog)" "naive.yml"; }
test_cdk_synth_scrubs_credentials_and_forbids_lookups() {
  d11_setup; export AWS_PROFILE=work AWS_ACCESS_KEY_ID=AKIAEXAMPLE CDK_DEFAULT_ACCOUNT=999999999999
  i11 cdk-synth; assert_status "$rc" 0 "$out"
  assert_contains "$(ilog)" "npm ci"; assert_contains "$(ilog)" "AWS_PROFILE=unset"; assert_contains "$(ilog)" "AWS_ACCESS_KEY_ID=unset"; assert_contains "$(ilog)" "CDK_DEFAULT_ACCOUNT=unset"
  assert_contains "$(ilog)" "CFG=/dev/null"; assert_contains "$(ilog)" "npm run synth"
  /usr/bin/grep -q -- '--no-lookups' "$LABS_DIR/day11/cdk/package.json" || fail "synth script lacks --no-lookups"
  assert_contains "$out" "AWS::S3::Bucket"
}
test_cdk_synth_copies_sources_and_never_runs_in_the_lab_folder() {
  d11_setup; i11 cdk-synth; assert_status "$rc" 0 "$out"
  [ -f "$DAY11_OUT/cdk/lib/stack.js" ] || fail "sources not copied"; [ ! -e "$LABS_DIR/day11/cdk/node_modules" ] || fail "node_modules in the lab folder"
}
test_cdk_synth_failure_is_not_swallowed() { d11_setup; export STUB_SYNTH_FAIL=1; i11 cdk-synth; assert_nonzero "$rc"; assert_contains "$out" "synth failed"; }
test_compare_lists_both_sides_and_needs_a_synth_first() {
  d11_setup; i11 compare; assert_nonzero "$rc"; assert_contains "$out" "cdk-synth"
  i11 cdk-synth; i11 compare; assert_status "$rc" 0 "$out"
  assert_contains "$out" "AWS::S3::Bucket"; assert_contains "$out" "aws_s3_bucket"; assert_contains "$out" "aws_cloudwatch_log_group"
}
test_pipeline_check_accepts_the_shipped_definition_and_prints_the_stages() {
  d11_setup; i11 pipeline-check; assert_status "$rc" 0 "$out"; assert_contains "$out" "Source"; assert_contains "$out" "CodeStarSourceConnection"; assert_contains "$out" "ECS"
}
test_pipeline_check_rejects_a_real_looking_account() {
  d11_setup; sed 's/111111111111/123456789012/' "$LABS_DIR/day11/pipeline/pipeline.json" > "$SB/p.json"; i11 pipeline-check "$SB/p.json"; assert_nonzero "$rc"; assert_contains "$out" "placeholder"
}
test_pipeline_check_rejects_broken_json_and_missing_file() {
  d11_setup; echo '{' > "$SB/p.json"; i11 pipeline-check "$SB/p.json"; assert_nonzero "$rc"; i11 pipeline-check "$SB/none.json"; assert_nonzero "$rc"
}
test_notes_check_lists_missing_keys() {
  d11_setup; printf 'ConnectionArn is the link. BranchName is main.\n' > "$SB/notes.md"; i11 notes-check "$SB/notes.md"; assert_nonzero "$rc"
  assert_contains "$out" "missing: FullRepositoryId"; assert_not_contains "$out" "missing: ConnectionArn"
}
test_notes_check_passes_when_all_keys_are_explained() {
  d11_setup; local f="$LABS_DIR/day11/pipeline/pipeline-notes.example.md"; [ -f "$f" ] || fail "no example notes"
  i11 notes-check "$f"; assert_status "$rc" 0 "$out"
}
test_down_removes_only_the_named_container_out_dir_and_optionally_the_image() {
  d11_setup; mkdir -p "$DAY11_OUT"; touch "$DAY11_OUT/x"; i11 down; assert_status "$rc" 0 "$out"
  assert_contains "$(ilog)" "docker rm -f opslab-ansible-target"; assert_not_contains "$(ilog)" "rmi"; [ ! -e "$DAY11_OUT" ] || fail "out kept"
  i11 down --image; assert_contains "$(ilog)" "docker rmi python:3.13-slim-bookworm"; assert_not_contains "$(ilog)" "prune"
}
test_down_is_repeatable_and_needs_docker() { d11_setup; i11 down; assert_status "$rc" 0 "$out"; i11 down; assert_status "$rc" 0 "$out"; export STUB_DOCKER=down; i11 down; assert_nonzero "$rc"; }
test_messages_hold_no_command_substitution() { ! /usr/bin/grep -n -E '(echo|die|ok|printf|warn)[^|;]*"[^"]*\$\(' "$I11" || fail "command substitution inside a message"; }
test_script_is_bash32_safe_and_has_no_aws_or_terraform_calls() {
  /bin/bash -n "$I11" || fail "syntax"
  ! /usr/bin/grep -n -E 'declare -A|mapfile|readarray|\$\{[a-zA-Z_]+,,\}|\|&' "$I11" || fail "bash 4 feature"
  ! /usr/bin/grep -n -E '^[^#]*(^|[ ;|(])(aws|terraform)( |$)' "$I11" || fail "aws or terraform call in the helper"
}
test_shipped_files_are_pinned_and_hold_no_secret() {
  local d=$LABS_DIR/day11
  ! /usr/bin/grep -rn -E ':latest|"latest"|\^|~' "$d/cdk/package.json" || fail "unpinned npm range"
  ! /usr/bin/grep -rn -i -E 'password|secret|token|AKIA' "$d/ansible" "$d/cdk/bin" "$d/cdk/lib" "$d/terraform" "$d/pipeline" || fail "secret-like word"
  /usr/bin/grep -q 'env' "$d/cdk/bin/app.js" || true
  ! /usr/bin/grep -n -E 'env: *\{|fromLookup|account:' "$d/cdk/bin/app.js" "$d/cdk/lib/stack.js" | /usr/bin/grep -v '//' | /usr/bin/grep -q . || fail "stack is not environment-agnostic"
}

# ---- fix round 1 ----
test_cdk_synth_scrubs_every_credential_variable_for_install_and_synth() {
  d11_setup; export AWS_PROFILE=work AWS_ACCESS_KEY_ID=AKIAEXAMPLE AWS_SECRET_ACCESS_KEY=s3cr3t AWS_SESSION_TOKEN=tok AWS_REGION=eu-west-1 AWS_DEFAULT_REGION=eu-west-1 CDK_DEFAULT_ACCOUNT=999999999999 CDK_DEFAULT_REGION=eu-west-1 AWS_SHARED_CREDENTIALS_FILE=/home/x/creds
  i11 cdk-synth; assert_status "$rc" 0 "$out"
  local l n=0; while IFS= read -r l; do n=$((n+1))
    for v in AWS_PROFILE AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_REGION AWS_DEFAULT_REGION CDK_DEFAULT_ACCOUNT CDK_DEFAULT_REGION; do
      case "$l" in *"$v=unset"*) ;; *) fail "$v not scrubbed in: $l" ;; esac
    done
    case "$l" in *"CFG=/dev/null"*"CRED=/dev/null"*) ;; *) fail "config or credentials file not pointed at /dev/null in: $l" ;; esac
  done < <(/usr/bin/grep '^npm ' "$STUB_LOG.iac")
  [ "$n" -ge 2 ] || fail "expected npm ci and npm run, saw $n"
  assert_contains "$(ilog)" "npm ci --no-audit --no-fund --ignore-scripts"
}
test_cdk_synth_fails_when_no_template_is_produced_even_if_an_old_one_exists() {
  d11_setup; mkdir -p "$DAY11_OUT/cdk/cdk.out"; echo '{"Resources":{}}' > "$DAY11_OUT/cdk/cdk.out/OpslabDay11.template.json"
  export STUB_SYNTH_NOTEMPLATE=1; i11 cdk-synth; assert_nonzero "$rc"; assert_contains "$out" "no template"
}
test_idem_fails_when_there_is_no_recap() { d11_setup; i11 ansible-setup; export STUB_TARGET_UP=1 STUB_NO_RECAP=1; i11 idem; assert_nonzero "$rc"; assert_not_contains "$out" "is idempotent"; }
test_idem_fails_when_only_the_second_run_fails() { d11_setup; i11 ansible-setup; export STUB_TARGET_UP=1 STUB_FAIL_SECOND=1; i11 idem; assert_nonzero "$rc"; assert_contains "$out" "second run failed"; }
test_idem_failure_prints_the_whole_second_run() {
  d11_setup; i11 ansible-setup; export STUB_TARGET_UP=1 STUB_CHANGED_SECOND=1; i11 idem; assert_nonzero "$rc"; assert_contains "$out" "TASK [task 1]"; assert_contains "$out" "TASK [task 6]"
}
test_play_passes_the_collections_path() {
  d11_setup; i11 ansible-setup; export STUB_TARGET_UP=1; i11 play; assert_status "$rc" 0 "$out"; assert_contains "$(ilog)" "COLL=$DAY11_OUT/collections"
}
test_play_refuses_a_stopped_container() { d11_setup; i11 ansible-setup; export STUB_TARGET_STOPPED=1; i11 play; assert_nonzero "$rc"; assert_contains "$out" "not running"; assert_not_contains "$(ilog)" "ansible-playbook"; }
test_target_drift_edits_the_config_inside_the_container() {
  d11_setup; export STUB_TARGET_UP=1; i11 target drift; assert_status "$rc" 0 "$out"
  assert_contains "$(ilog)" "docker exec opslab-ansible-target sh -c echo log_level=debug >> /opt/opslab/opslab.conf"
  assert_not_contains "$out" "log_level"
}
test_target_drift_refuses_without_a_running_container() { d11_setup; i11 target drift; assert_nonzero "$rc"; assert_not_contains "$(ilog)" "docker exec"; }
test_target_show_lists_both_folders() { d11_setup; export STUB_TARGET_UP=1; i11 target show; assert_status "$rc" 0 "$out"; assert_contains "$(ilog)" "/opt/opslab-naive"; assert_contains "$(ilog)" "/opt/opslab/opslab.conf"; }
test_down_fails_when_the_container_cannot_be_removed() {
  d11_setup; export STUB_TARGET_UP=1 STUB_RM_FAIL=1; i11 down; assert_nonzero "$rc"; assert_not_contains "$out" "OK:"
}
test_down_succeeds_when_the_container_is_gone_afterwards() { d11_setup; export STUB_TARGET_UP=1; i11 down; assert_status "$rc" 0 "$out"; assert_contains "$out" "OK:"; }
test_down_refuses_an_output_folder_that_is_not_out_day11() {
  d11_setup; local keep="$SB/keep"; mkdir -p "$keep"; touch "$keep/precious"
  export DAY11_OUT="$keep"; i11 down; assert_nonzero "$rc"; assert_contains "$out" "out/day11"; [ -e "$keep/precious" ] || fail "foreign folder deleted"
  export DAY11_OUT="$SB/a/../keep/out/day11"; i11 down; assert_nonzero "$rc"
  assert_not_contains "$(ilog)" "docker rm"
}

# ---- fix round 2 ----
test_target_show_fails_when_the_playbook_has_not_run() {
  [ ! -e /opt/opslab ] || { echo "skipped: /opt/opslab exists on this machine"; return 0; }
  d11_setup; export STUB_TARGET_UP=1 STUB_EXEC_REAL=1; i11 target show; assert_nonzero "$rc"; assert_contains "$out" "playbook run yet"
}
test_target_drift_message_does_not_say_how() { d11_setup; export STUB_TARGET_UP=1; i11 target drift; assert_status "$rc" 0 "$out"; assert_contains "$out" "the target was changed by hand"; assert_not_contains "$out" "config"; }
