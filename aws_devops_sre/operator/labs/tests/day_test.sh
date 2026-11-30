# Tests for tests/day.sh (the day checker) and the Day 0/1 scripts. Sourced by run.sh; each test runs in a sandbox.
# DAY_SH can point at another checker (used to prove the tests fail against a checker that checks nothing).
DAY_SH=${DAY_SH:-$TESTS_DIR/day.sh}

# mk: copy the real Day 0 and Day 1 files into a fixture operator/ tree under the sandbox; sets OP_DIR
mk() {
  local real; real=$(cd "$LABS_DIR/.." && pwd)
  OP_DIR=$SB/op; export OP_DIR
  mkdir -p "$OP_DIR/content" "$OP_DIR/labs"
  cp "$real"/*.md "$OP_DIR/"
  cp "$real"/content/day0[01].md "$OP_DIR/content/"
  cp -R "$real/labs/day00" "$real/labs/day01" "$OP_DIR/labs/"
  cp -R "$real/labs/lib" "$OP_DIR/labs/lib"
}
# mk2: a Day 2 fixture made from Day 1, with a Spaced review section when $1 = with
mk2() {
  mk
  sed -e 's/^# Day 1 /# Day 2 /' -e 's#labs/day01/#labs/day02/#g' "$OP_DIR/content/day01.md" > "$OP_DIR/content/day02.md"
  mkdir -p "$OP_DIR/labs/day02"
  cp "$OP_DIR"/labs/day01/*.md "$OP_DIR/labs/day02/"
  if [ "${1:-}" = with ]; then
    awk '/^## Teardown$/ { print "## Spaced review\n\n- Recall: which two policies does a role have?\n- Recall: what does -/+ mean?\n"} {print}' "$OP_DIR/content/day02.md" > "$OP_DIR/content/day02.md.t"
    mv "$OP_DIR/content/day02.md.t" "$OP_DIR/content/day02.md"
  fi
}
run_day() { out=$(/bin/bash "$DAY_SH" "$1" 2>&1) && rc=0 || rc=$?; }
expect_fail() { # expect_fail NN "text"
  run_day "$1"
  assert_nonzero "$rc" "(checker accepted a defect)"
  assert_contains "$out" "$2"
}

test_real_day00_and_day01_pass() {
  mk
  run_day 00; assert_status "$rc" 0 "day 00: $out"; assert_contains "$out" "all checks passed"
  run_day 01; assert_status "$rc" 0 "day 01: $out"
}
test_bad_usage_exit_2() {
  mk; out=$(/bin/bash "$DAY_SH" 99 2>&1) && rc=0 || rc=$?; assert_status "$rc" 2
  out=$(/bin/bash "$DAY_SH" 2>&1) && rc=0 || rc=$?; assert_status "$rc" 2
}
test_missing_solution_fails() { mk; rm "$OP_DIR/labs/day01/SOLUTION.md"; expect_fail 01 "SOLUTION.md"; }
test_missing_teardown_md_fails() { mk; rm "$OP_DIR/labs/day01/teardown.md"; expect_fail 01 "teardown.md"; }
test_section_out_of_order_fails() {
  mk
  sed -i.bak 's/^## Predict first$/## Predict early/' "$OP_DIR/content/day01.md"
  expect_fail 01 "sections:"
}
test_sections_swapped_fails() {
  mk
  # move "## Anti-patterns" heading below "## Try at work": rename both so the order flips
  sed -i.bak -e 's/^## Anti-patterns$/## TMPX/' -e 's/^## Try at work (read-only)$/## Anti-patterns/' -e 's/^## TMPX$/## Try at work (read-only)/' "$OP_DIR/content/day01.md"
  expect_fail 01 "out of order"
}
test_spaced_review_forbidden_on_day1() {
  mk
  awk '/^## Teardown$/ { print "## Spaced review\n\n- one\n- two\n"} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "must not have '## Spaced review'"
}
test_spaced_review_required_from_day2() {
  mk2 without; expect_fail 02 "needs '## Spaced review'"
}
test_day2_with_spaced_review_passes() {
  mk2 with; run_day 02; assert_status "$rc" 0 "$out"
}
test_three_exercises_fail() {
  mk; sed -i.bak 's/^### Exercise 4 /### Task 4 /' "$OP_DIR/content/day01.md"; expect_fail 01 "exercises:"
}
test_missing_hint_fails() {
  mk
  awk '/^\*\*Hint:\*\*/ && !d {sub(/\*\*Hint:\*\*/,"Tip:"); d=1} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "exercises:"
}
test_missing_solution_sketch_fails() {
  mk
  awk '/^\*\*Solution sketch:\*\*/ && !d {sub(/\*\*Solution sketch:\*\*/,"Answer:"); d=1} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "exercises:"
}
test_guidance_without_use_cases_fails() {
  mk; sed -i.bak 's/^### Use cases$/### Cases/' "$OP_DIR/content/day01.md"; expect_fail 01 "guidance:"
}
test_guidance_item_without_url_fails() {
  mk
  # strip the URLs from every Practice item
  awk '/^### Practice$/ {p=1} p && /^## / {p=0} p {gsub(/\]\(https?:[^)]*\)/,"]")} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "guidance:"
}
test_too_short_fails() { mk; head -n 120 "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"; expect_fail 01 "length:"; }
test_too_long_fails() {
  mk; i=0; while [ $i -lt 200 ]; do echo "filler line $i"; i=$((i+1)); done >> "$OP_DIR/content/day01.md"; expect_fail 01 "length:"
}
test_account_id_in_content_fails() { mk; echo "my account is 123456789012 here" >> "$OP_DIR/content/day01.md"; expect_fail 01 "123456789012"; }
test_account_id_in_lab_script_fails() { mk; echo "# acct 210987654321" >> "$OP_DIR/labs/day01/inventory.sh"; expect_fail 01 "210987654321"; }
test_placeholder_ids_allowed() { mk; echo "ids 111111111111 and 222222222222." >> "$OP_DIR/content/day01.md"; run_day 01; assert_not_contains "$out" "ids:  "; assert_contains "$out" "PASS  ids"; }
test_broken_link_fails() { mk; echo "See [x](nope.md)." >> "$OP_DIR/content/day01.md"; expect_fail 01 "nope.md"; }
test_later_day_link_allowed() {
  mk; echo "See [d9](day09.md), [c](checkpoint1.md) and [cap](capstone.md)." >> "$OP_DIR/content/day01.md"
  run_day 01; assert_contains "$out" "PASS  links"; assert_contains "$out" "day09.md"
}
test_link_inside_code_fence_ignored() {
  mk; printf '\n```text\n[x](nope.md)\n```\n' >> "$OP_DIR/content/day01.md"; run_day 01; assert_contains "$out" "PASS  links"
}
test_bare_terraform_apply_fails() {
  mk; printf '\n```sh\nterraform apply\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"
}
test_bare_terraform_chdir_destroy_fails() {
  mk; printf '\n```sh\nterraform -chdir=layers/base destroy\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"
}
test_terraform_init_backend_false_allowed() {
  mk; printf '\n```sh\nterraform init -backend=false\n```\n' >> "$OP_DIR/content/day01.md"; run_day 01; assert_contains "$out" "PASS  terraform"
}
test_script_terraform_without_guard_fails() {
  mk; printf '#!/usr/bin/env bash\nterraform apply\n' > "$OP_DIR/labs/day01/bad.sh"; expect_fail 01 "require_account"
}
test_script_syntax_error_fails() {
  mk; printf '#!/usr/bin/env bash\nif then fi (\n' > "$OP_DIR/labs/day01/bad.sh"; expect_fail 01 "syntax:"
}
test_fault_explanation_in_readme_fails() {
  mk; printf '\nRoot cause: the trust policy lost the principal.\n' >> "$OP_DIR/labs/day01/README.md"; expect_fail 01 "faults:"
}
test_fault_explanation_in_content_fails() {
  mk; printf '\nThe fault is a wrong external id.\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "faults:"
}
test_fault_explanation_in_solution_allowed() {
  mk; printf '\nRoot cause: the trust policy lost the principal.\n' >> "$OP_DIR/labs/day01/SOLUTION.md"; run_day 01; assert_status "$rc" 0 "$out"
}
test_teardown_link_required() {
  mk; sed -i.bak 's#labs/day01/teardown.md#teardown-file#g' "$OP_DIR/content/day01.md"; expect_fail 01 "teardown:"
}
test_missing_title_fails() { mk; sed -i.bak '1s/.*/# Something/' "$OP_DIR/content/day01.md"; expect_fail 01 "title:"; }
test_done_when_needs_checkboxes() { mk; sed -i.bak 's/^- \[ \] /- /' "$OP_DIR/content/day01.md"; expect_fail 01 "done:"; }

# ---- Day 0 / Day 1 scripts under the aws stub ----
test_inventory_is_read_only_and_reads_everything() {
  write_env ENABLE_ACCOUNT_B=false ACCOUNT_A_ID=444444444444
  out=$(/bin/bash "$LABS_DIR/day01/inventory.sh" 2>&1) && rc=0 || rc=$?
  assert_status "$rc" 0 "$out"; assert_contains "$out" "all sections read"
  assert_no_mutating
}
test_inventory_fails_when_a_section_cannot_be_read() {
  write_env ENABLE_ACCOUNT_B=false ACCOUNT_A_ID=444444444444
  export STUB_DENY='A|ap-southeast-1|ecr?describe-repositories'
  out=$(/bin/bash "$LABS_DIR/day01/inventory.sh" 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "COULD NOT READ"; assert_contains "$out" "INCOMPLETE"
}
test_inventory_wrong_account_makes_no_calls_but_sts() {
  write_env ENABLE_ACCOUNT_B=false ACCOUNT_A_ID=444444444444; export STUB_ACCOUNT=999999999999
  out=$(/bin/bash "$LABS_DIR/day01/inventory.sh" 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "999999999999"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "ec2 describe-vpcs"
}
test_inventory_b_refused_when_b_disabled() {
  write_env ENABLE_ACCOUNT_B=false
  out=$(/bin/bash "$LABS_DIR/day01/inventory.sh" B 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "ENABLE_ACCOUNT_B=false"
}
test_budget_created_when_missing_and_skipped_when_present() {
  write_env ACCOUNT_A_ID=444444444444
  export STUB_BUDGET=none
  out=$(/bin/bash "$LABS_DIR/day00/create-budget.sh" A you@example.com 2>&1) && rc=0 || rc=$?
  assert_status "$rc" 0 "$out"; assert_contains "$(cat "$STUB_LOG")" "budgets create-budget"
  assert_contains "$(cat "$STUB_LOG")" "IncludeCredit\":false"; assert_contains "$(cat "$STUB_LOG")" "Threshold\":10"; assert_contains "$(cat "$STUB_LOG")" "Threshold\":15"
  : > "$STUB_LOG"; unset STUB_BUDGET
  out=$(/bin/bash "$LABS_DIR/day00/create-budget.sh" A you@example.com 2>&1) && rc=0 || rc=$?
  assert_status "$rc" 0 "$out"; assert_not_contains "$(cat "$STUB_LOG")" "create-budget"
}
test_budget_bad_email_and_wrong_account_refused() {
  write_env ACCOUNT_A_ID=444444444444
  out=$(/bin/bash "$LABS_DIR/day00/create-budget.sh" A 'a"b@x.com' 2>&1) && rc=0 || rc=$?; assert_nonzero "$rc"
  export STUB_ACCOUNT=999999999999
  out=$(/bin/bash "$LABS_DIR/day00/create-budget.sh" A you@example.com 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "create-budget"
}
test_w1_budget_for_account_b_uses_b_only() {
  write_env; export STUB_BUDGET=none
  out=$(/bin/bash "$LABS_DIR/day00/create-budget.sh" B you@example.com 2>&1) && rc=0 || rc=$?
  assert_status "$rc" 0 "$out"; assert_contains "$out" "account B"
  l=$(/usr/bin/grep "budgets create-budget" "$STUB_LOG")
  assert_contains "$l" "--profile lab-b"; assert_contains "$l" "--account-id 555555555555"
  assert_not_contains "$(/usr/bin/grep budgets "$STUB_LOG")" "444444444444"
  : > "$STUB_LOG"
  out=$(/bin/bash "$LABS_DIR/day00/create-budget.sh" A you@example.com 2>&1) && rc=0 || rc=$?
  assert_status "$rc" 0 "$out"; assert_contains "$(/usr/bin/grep "budgets create-budget" "$STUB_LOG")" "--account-id 444444444444"
}
test_w1_budget_for_account_b_guarded() {
  write_env; export STUB_BUDGET=none STUB_ACCOUNT_B=999999999999
  out=$(/bin/bash "$LABS_DIR/day00/create-budget.sh" B you@example.com 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "999999999999"; assert_not_contains "$(cat "$STUB_LOG")" "budgets"
  unset STUB_ACCOUNT_B; write_env ENABLE_ACCOUNT_B=false
  out=$(/bin/bash "$LABS_DIR/day00/create-budget.sh" B you@example.com 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "ENABLE_ACCOUNT_B"; assert_not_contains "$(cat "$STUB_LOG")" "budgets"
  write_env
  out=$(/bin/bash "$LABS_DIR/day00/create-budget.sh" C you@example.com 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "budgets"
}
test_w1_budget_needs_the_account_first() {
  write_env; export STUB_BUDGET=none
  for a in "you@example.com" "A" "you@example.com A" "a you@example.com" "A you@example.com extra" ""; do
    out=$(/bin/bash "$LABS_DIR/day00/create-budget.sh" $a 2>&1) && rc=0 || rc=$?
    assert_status "$rc" 2 "'$a': $out"; assert_contains "$out" "usage: create-budget.sh A|B EMAIL"
  done
  [ ! -s "$STUB_LOG" ] || fail "aws was called"
}
test_org_b_refuses_member_of_other_org() {
  write_env ACCOUNT_A_ID=444444444444
  mkdir -p "$SB/resp"; export STUB_RESP="$SB/resp"
  echo "888888888888" > "$SB/resp/any.any.organizations.describe-organization"
  out=$(printf '444444444444\n' | /bin/bash "$LABS_DIR/day00/org-b.sh" create-org 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "MEMBER of an organization"
  assert_not_contains "$(cat "$STUB_LOG")" "create-organization"
}
test_org_b_create_needs_confirmation() {
  write_env ACCOUNT_A_ID=444444444444
  mkdir -p "$SB/resp"; export STUB_RESP="$SB/resp"
  echo "ERR:An error occurred (AWSOrganizationsNotInUseException) when calling the DescribeOrganization operation" > "$SB/resp/any.any.organizations.describe-organization"
  out=$(printf 'y\n' | /bin/bash "$LABS_DIR/day00/org-b.sh" create-org 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "Free Plan account"; assert_contains "$out" "no longer be able to use or earn credits"
  assert_contains "$out" "type the account ID"; assert_not_contains "$(cat "$STUB_LOG")" "create-organization"
  out=$(printf '999999999999\n' | /bin/bash "$LABS_DIR/day00/org-b.sh" create-org 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "create-organization"
  out=$(printf '444444444444\n' | /bin/bash "$LABS_DIR/day00/org-b.sh" create-org 2>&1) && rc=0 || rc=$?
  assert_status "$rc" 0 "$out"; assert_contains "$(cat "$STUB_LOG")" "create-organization --feature-set ALL"
}
test_role_drill_refuses_root_and_wrong_account() {
  write_env ACCOUNT_A_ID=444444444444
  export STUB_ARN=arn:aws:iam::444444444444:root
  out=$(/bin/bash "$LABS_DIR/day01/role-drill.sh" create 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "root"; assert_not_contains "$(cat "$STUB_LOG")" "create-role"
  unset STUB_ARN; export STUB_ACCOUNT=999999999999
  out=$(/bin/bash "$LABS_DIR/day01/role-drill.sh" create 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_not_contains "$(cat "$STUB_LOG")" "create-role"
}

# ======== reviewer mutations M1-M19 (round 1): each mutated copy must FAIL the checker ========
test_m01_two_ids_adjacent() { mk; echo "ids 111111111111 123456789012 here" >> "$OP_DIR/content/day01.md"; expect_fail 01 "123456789012"; }
test_m02_two_ids_comma() { mk; echo "ids 111111111111,123456789012 here" >> "$OP_DIR/content/day01.md"; expect_fail 01 "123456789012"; }
test_m03_dashed_id() { mk; echo "id 1234-5678-9012 here" >> "$OP_DIR/content/day01.md"; expect_fail 01 "ids:"; }
test_m03b_dashed_id_in_readme() { mk; echo "id 1234-5678-9012 here" >> "$OP_DIR/labs/day01/README.md"; expect_fail 01 "ids:"; }
test_m04_skeleton_file() {
  mk
  awk '/^#/{print; print ""}' "$OP_DIR/content/day01.md" > "$OP_DIR/t"
  i=0; while [ $i -lt 260 ]; do echo; i=$((i+1)); done >> "$OP_DIR/t"; mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "sections:"
}
test_m05_core_sections_emptied() {
  mk
  awk '/^## /{skip = ($0=="## Core concepts" || $0=="## AWS guidance")} !skip || /^## /{print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t"
  i=0; while [ $i -lt 200 ]; do echo "$i"; i=$((i+1)); done >> "$OP_DIR/t"; mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "holds only"
}
test_m06_all_hints_under_one_exercise() {
  mk
  awk '/^### Exercise/{b++} b>1 && /^\*\*Hint/{sub(/\*\*Hint:\*\*/,"Hint:")} b>1 && /^\*\*Solution sketch/{sub(/\*\*Solution sketch:\*\*/,"Sketch:")}
       {print} /^\*\*Hint/ && b==1 && !d {print "\n**Hint:** a second hint filler text\n\n**Hint:** third hint filler text\n\n**Hint:** fourth hint filler text"; d=1}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "exercises:"
}
test_m07_empty_hint() {
  mk
  awk '/^\*\*Hint/ && !d {print "**Hint:**"; d=1; skip=1; next} skip && NF {next} {skip=0; print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "empty Hint"
}
test_m08_lab_trio_one_newline() {
  mk; for f in README SOLUTION teardown; do printf '\n' > "$OP_DIR/labs/day01/$f.md"; done
  expect_fail 01 "files:"
}
test_m09_duplicate_lab_heading() { mk; printf '\n## Lab\n\nSome more words so that this section is not empty at all, really.\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "duplicate heading"; }
test_m10_try_at_work_delete_role() {
  mk
  awk '/^## Try at work/{t=1} t && /^```sh/ && !d {print; print "aws iam delete-role --role-name SOME_ROLE --profile WORK_PROFILE"; d=1; next} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "tryatwork:"
}
test_m10b_try_at_work_other_command() {
  mk
  awk '/^## Try at work/{t=1} t && /^```sh/ && !d {print; print "rm -rf ~/.aws"; d=1; next} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "tryatwork:"
}
test_m11_indented_fence_terraform_apply() { mk; printf '\n  ```sh\n  terraform apply\n  ```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"; }
test_m12_inline_terraform_apply() { mk; printf '\nNow run `terraform apply` in the layer.\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"; }
test_m13_terraform_workspace_new() { mk; printf '\n```sh\nterraform workspace new x\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"; }
test_m13b_inline_workspace() { mk; printf '\nTry `terraform workspace select a`.\n' >> "$OP_DIR/labs/day01/README.md"; expect_fail 01 "terraform:"; }
test_m14_nat_gateway_in_drill() { mk; printf 'resource "aws_nat_gateway" "x" {}\n' > "$OP_DIR/labs/day01/drill/lock/nat.tf"; expect_fail 01 "forbidden:"; }
test_m14b_eks_in_content() { mk; printf '\n```sh\naws eks create-cluster --name x\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "forbidden:"; }
test_m15_guard_only_in_comment() {
  mk; printf '#!/usr/bin/env bash\n# require_account A\nterraform init\n' > "$OP_DIR/labs/day01/bad.sh"; expect_fail 01 "require_account"
}
test_m16_unguarded_script_in_subfolder() {
  mk; printf '#!/usr/bin/env bash\nterraform init\n' > "$OP_DIR/labs/day01/drill/x.sh"; expect_fail 01 "require_account"
}
test_m16b_unguarded_wrapper_call() {
  mk; printf '#!/usr/bin/env bash\naws_a s3 ls\n' > "$OP_DIR/labs/day01/y.sh"; expect_fail 01 "require_account"
}
test_m17_spoiler_in_readme() { mk; printf '\nThe fault is the principal in the trust policy.\n' >> "$OP_DIR/labs/day01/README.md"; expect_fail 01 "faults:"; }
test_m17b_spoiler_in_teardown() { mk; printf '\nRoot cause: the external id.\n' >> "$OP_DIR/labs/day01/teardown.md"; expect_fail 01 "faults:"; }
test_m18_gnu_sed_flag() { mk; printf '\n```sh\nsed -i '"'"'s/a/b/'"'"' file.txt\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "gnu:"; }
test_m18b_gnu_readlink_f() { mk; printf '\n```zsh\nreadlink -f aws\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "gnu:"; }
test_m19_tfstate_and_generated_are_skipped() {
  mk
  echo '{"account": "123456789012"}' > "$OP_DIR/labs/day01/drill/import/terraform.tfstate"
  echo '{"account": "123456789012"}' > "$OP_DIR/labs/day01/drill/import/terraform.tfstate.backup"
  echo '# arn:aws:iam::123456789012:role/x' > "$OP_DIR/labs/day01/drill/import/generated.tf"
  echo 'provider "registry" { v = "123456789012" }' > "$OP_DIR/labs/day01/drill/import/.terraform.lock.hcl"
  mkdir -p "$OP_DIR/labs/day01/drill/import/.terraform"; echo 123456789012 > "$OP_DIR/labs/day01/drill/import/.terraform/x"
  run_day 01; assert_status "$rc" 0 "$out"
}
test_dates_are_not_ids() { mk; echo "dates 2026-11-29, 2027-01-31 and 2025-07-09 stay fine" >> "$OP_DIR/content/day01.md"; run_day 01; assert_contains "$out" "PASS  ids"; }
test_indented_fence_with_comment_ignored_and_read_only_try_ok() { mk; run_day 01; assert_contains "$out" "PASS  tryatwork"; }

# ======== script tests with a stateful aws stub and a terraform stub (I5) ========
use_day_stubs() { # replaces the shared stub with a small stateful IAM/S3 fake; scripts run from a sandbox copy
  mkdir -p "$SB/st/roles" "$SB/st/buckets" "$SB/labs"
  cp -R "$LABS_DIR/lib" "$SB/labs/lib"; cp -R "$LABS_DIR/day01" "$SB/labs/day01"; cp -R "$LABS_DIR/day00" "$SB/labs/day00"
  export STUB_ST=$SB/st
  cat > "$SB/bin/aws" <<'EOS'
#!/bin/bash
echo "aws $*" >> "${STUB_LOG:-/dev/null}"
st=$STUB_ST; acct=${STUB_ACCOUNT:-444444444444}; arn=${STUB_ARN:-arn:aws:iam::$acct:user/learner}
prof=; query=; rname=; trust=; pol=; extid=; rarn=; bucket=; pos=()
while [ $# -gt 0 ]; do
  case "$1" in
    --profile) prof=$2; shift 2 ;; --region|--output) shift 2 ;; --query) query=$2; shift 2 ;;
    --role-name) rname=$2; shift 2 ;; --assume-role-policy-document) trust=$2; shift 2 ;; --policy-document) pol=$2; shift 2 ;;
    --external-id) extid=$2; shift 2 ;; --role-arn) rarn=$2; shift 2 ;; --bucket) bucket=$2; shift 2 ;;
    --*) shift ;; *) pos+=("$1"); shift ;;
  esac
done
svc=${pos[0]:-}; verb=${pos[1]:-}
if [ -n "${AWS_ACCESS_KEY_ID:-}" ]; then   # a call made with assumed-role credentials
  rn=$(cat "$st/session-role")
  case "$svc $verb" in
    "sts get-caller-identity") printf '%s\tarn:aws:sts::%s:assumed-role/%s/opslab-d1\n' "$acct" "$acct" "$rn" ;;
    "ec2 describe-vpcs") if grep -q 'ec2:DescribeVpcs' "$st/roles/$rn.policy"; then echo vpc-0stub; else echo "An error occurred (UnauthorizedOperation) when calling DescribeVpcs" >&2; exit 254; fi ;;
    *) echo "An error occurred (AccessDenied) when calling $verb" >&2; exit 254 ;;
  esac
  exit 0
fi
case "$svc $verb" in
  "sts get-caller-identity")
    case "$query" in Arn) echo "$arn" ;; Account) echo "$acct" ;; *) printf '%s\t%s\n' "$acct" "$arn" ;; esac ;;
  "iam get-role")
    if [ -e "$st/roles/$rname" ]; then
      case "$query" in Role.AssumeRolePolicyDocument) cat "$st/roles/$rname.trust" ;; *) echo "arn:aws:iam::$acct:role/$rname" ;; esac
    else echo "An error occurred (NoSuchEntity) when calling the GetRole operation: not found" >&2; exit 254; fi ;;
  "iam create-role") : > "$st/roles/$rname"; printf '%s' "$trust" > "$st/roles/$rname.trust"; echo "arn:aws:iam::$acct:role/$rname" ;;
  "iam update-assume-role-policy") printf '%s' "$pol" > "$st/roles/$rname.trust" ;;
  "iam put-role-policy") printf '%s' "$pol" > "$st/roles/$rname.policy" ;;
  "iam get-role-policy") cat "$st/roles/$rname.policy" ;;
  "iam list-role-policies") if [ -e "$st/roles/$rname.policy" ]; then echo read-only; else echo None; fi ;;
  "iam delete-role-policy") rm -f "$st/roles/$rname.policy" ;;
  "iam delete-role") rm -f "$st/roles/$rname" "$st/roles/$rname.trust" ;;
  "sts assume-role")
    rn=${rarn##*/}
    [ -e "$st/roles/$rn" ] || { echo "An error occurred (AccessDenied) when calling the AssumeRole operation" >&2; exit 254; }
    want=$(jq -r '.Statement[0].Condition.StringEquals["sts:ExternalId"]' "$st/roles/$rn.trust")
    who=$(jq -r '.Statement[0].Principal.AWS' "$st/roles/$rn.trust")
    if [ "$want" != "$extid" ] || [ "$who" != "$arn" ]; then echo "An error occurred (AccessDenied) when calling the AssumeRole operation: not authorized" >&2; exit 254; fi
    echo "$rn" > "$st/session-role"; printf 'ASIASTUB\tsecret\ttoken\n' ;;
  "s3api head-bucket") [ -e "$st/buckets/$bucket" ] || { echo "An error occurred (404) when calling the HeadBucket operation: Not Found" >&2; exit 254; } ;;
  "s3api create-bucket") : > "$st/buckets/$bucket" ;;
  "s3api delete-bucket") rm -f "$st/buckets/$bucket" ;;
esac
exit 0
EOS
  cat > "$SB/bin/terraform" <<'EOS'
#!/bin/bash
echo "terraform $*" >> "${STUB_LOG:-/dev/null}.tf"
echo "ENV IGNORE=${AWS_IGNORE_CONFIGURED_ENDPOINT_URLS:-} WS=${TF_WORKSPACE-}" >> "${STUB_LOG:-/dev/null}.tfenv"
case "$*" in version*) echo "Terraform v1.16.1" ;; esac
exit 0
EOS
  chmod +x "$SB/bin/aws" "$SB/bin/terraform"
  write_env ACCOUNT_A_ID=444444444444 ENABLE_ACCOUNT_B=false
  : > "$STUB_LOG.tf"; : > "$STUB_LOG.tfenv"
}
dtf() { out=$(/bin/bash "$SB/labs/day01/drill-tf.sh" "$@" 2>&1 </dev/null) && rc=0 || rc=$?; }
rdrill() { out=$(/bin/bash "$SB/labs/day01/role-drill.sh" "$@" 2>&1 </dev/null) && rc=0 || rc=$?; }

test_drill_tf_import_plan_happy_path() {
  use_day_stubs
  dtf import plan -generate-config-out=generated.tf
  assert_status "$rc" 0 "$out"
  log=$(cat "$STUB_LOG.tf")
  assert_contains "$log" "init -input=false"
  assert_contains "$log" "plan -var profile=lab-a -var account_id=444444444444 -var role_name=opslab-d1-imported -generate-config-out=generated.tf"
  assert_contains "$(cat "$STUB_LOG.tfenv")" "IGNORE=true"
  assert_contains "$(cat "$STUB_LOG.tfenv")" "WS=default"
}
test_drill_tf_refuses_wrong_account_without_terraform() {
  use_day_stubs; export STUB_ACCOUNT=999999999999
  dtf import plan; assert_nonzero "$rc"; assert_contains "$out" "999999999999"
  [ ! -s "$STUB_LOG.tf" ] || fail "terraform ran on the wrong account"
}
test_drill_tf_refuses_ambient_tf_var_and_bad_flags() {
  use_day_stubs; export TF_VAR_profile=other
  dtf import plan; assert_nonzero "$rc"; assert_contains "$out" "TF_VAR"
  unset TF_VAR_profile
  for flag in -var-file=x.tfvars -target=aws_iam_role.imported -destroy -lock=false "-var=profile=x" -state=x; do
    dtf import plan "$flag"; assert_nonzero "$rc" "$flag"; assert_contains "$out" "not allowed"
  done
  [ ! -s "$STUB_LOG.tf" ] || fail "terraform ran despite a refused flag"
}
test_drill_tf_refuses_errored_state_and_workspace() {
  use_day_stubs
  : > "$SB/labs/day01/drill/import/errored.tfstate"
  dtf import plan; assert_nonzero "$rc"; assert_contains "$out" "errored.tfstate"
  rm "$SB/labs/day01/drill/import/errored.tfstate"
  mkdir -p "$SB/labs/day01/drill/import/.terraform"; echo other > "$SB/labs/day01/drill/import/.terraform/environment"
  dtf import plan; assert_nonzero "$rc"; assert_contains "$out" "workspace"
  [ ! -s "$STUB_LOG.tf" ] || fail "terraform ran with a bad drill directory"
}
test_drill_tf_lock_lifecycle_idempotent() {
  use_day_stubs
  dtf lock plan; assert_nonzero "$rc"; assert_contains "$out" "bucket-create"
  dtf lock destroy; assert_status "$rc" 0 "$out"; assert_contains "$out" "no drill state to destroy"
  dtf lock bucket-create; assert_status "$rc" 0 "$out"
  dtf lock bucket-create; assert_status "$rc" 0 "$out"; assert_contains "$out" "already exists"
  dtf lock init; assert_status "$rc" 0 "$out"
  cfg=$SB/labs/out/day1-lock.backend.hcl
  assert_contains "$(cat "$cfg")" "use_lockfile        = true"
  assert_contains "$(cat "$cfg")" 'allowed_account_ids = ["444444444444"]'
  assert_contains "$(cat "$cfg")" "opslab-d1-state-444444444444"
  assert_contains "$(cat "$STUB_LOG.tf")" "-reconfigure -backend-config="; assert_contains "$(cat "$STUB_LOG.tf")" "labs/out/day1-lock.backend.hcl"
  dtf lock plan; assert_status "$rc" 0 "$out"
  out=$(printf 'n\n' | /bin/bash "$SB/labs/day01/drill-tf.sh" lock bucket-delete 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; [ -e "$STUB_ST/buckets/opslab-d1-state-444444444444" ] || fail "bucket deleted without confirmation"
  out=$(printf 'y\n' | /bin/bash "$SB/labs/day01/drill-tf.sh" lock bucket-delete 2>&1) && rc=0 || rc=$?
  assert_status "$rc" 0 "$out"; [ ! -e "$STUB_ST/buckets/opslab-d1-state-444444444444" ] || fail "bucket still there"
  dtf lock bucket-delete; assert_status "$rc" 0 "$out"; assert_contains "$out" "already gone"
}
test_role_drill_create_assume_break_fix() {
  use_day_stubs
  rdrill assume; assert_nonzero "$rc"; assert_contains "$out" "does not exist"
  rdrill create; assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_ST/roles/opslab-d1-reader.trust")" "arn:aws:iam::444444444444:user/learner"
  assert_contains "$(cat "$STUB_ST/roles/opslab-d1-reader.trust")" "opslab-d1-ext"
  n1=$(/usr/bin/grep -c 'iam create-role' "$STUB_LOG")
  rdrill create; assert_status "$rc" 0 "$out"; assert_eq "$(/usr/bin/grep -c 'iam create-role' "$STUB_LOG")" "$n1"
  cp "$STUB_ST/roles/opslab-d1-reader.trust" "$SB/trust.orig"; cp "$STUB_ST/roles/opslab-d1-reader.policy" "$SB/policy.orig"
  rdrill assume; assert_status "$rc" 0 "$out"; assert_contains "$out" "assumed-role/opslab-d1-reader"; assert_contains "$out" "vpc-0stub"
  rdrill break-external-id; assert_status "$rc" 0 "$out"
  rdrill assume; assert_nonzero "$rc"; assert_contains "$out" "assume-role FAILED"
  rdrill fix; assert_status "$rc" 0 "$out"
  rdrill break-principal; rdrill assume; assert_nonzero "$rc"
  rdrill fix
  rdrill break-policy; rdrill assume; assert_status "$rc" 0 "$out"; assert_contains "$out" "UnauthorizedOperation"
  rdrill fix; assert_status "$rc" 0 "$out"
  assert_eq "$(jq -S . "$STUB_ST/roles/opslab-d1-reader.trust")" "$(jq -S . "$SB/trust.orig")"
  assert_eq "$(jq -S . "$STUB_ST/roles/opslab-d1-reader.policy")" "$(jq -S . "$SB/policy.orig")"
}
test_role_drill_blind_reveal_fix_delete() {
  use_day_stubs
  rdrill create
  rdrill blind; assert_status "$rc" 0 "$out"; assert_not_contains "$out" "external"
  assert_not_contains "$out" "principal"
  rec=$SB/state/day1-blind.txt; [ -s "$rec" ] || fail "blind choice not recorded"
  rdrill blind; assert_nonzero "$rc"; assert_contains "$out" "already recorded"
  rdrill reveal; assert_status "$rc" 0 "$out"; assert_contains "$out" "$(cat "$rec")"
  rdrill fix; assert_status "$rc" 0 "$out"; [ ! -e "$rec" ] || fail "record not cleared by fix"
  rdrill create-target; assert_status "$rc" 0 "$out"
  rdrill delete; assert_status "$rc" 0 "$out"
  [ ! -e "$STUB_ST/roles/opslab-d1-reader" ] && [ ! -e "$STUB_ST/roles/opslab-d1-imported" ] || fail "roles remain"
  rdrill delete; assert_status "$rc" 0 "$out"; assert_contains "$out" "not present"
}
test_role_drill_refuses_root_and_wrong_account_with_stateful_stub() {
  use_day_stubs; export STUB_ARN=arn:aws:iam::444444444444:root
  rdrill create; assert_nonzero "$rc"; assert_contains "$out" "root"; [ ! -e "$STUB_ST/roles/opslab-d1-reader" ] || fail "role created for root"
  unset STUB_ARN; export STUB_ACCOUNT=999999999999
  rdrill create; assert_nonzero "$rc"; [ ! -e "$STUB_ST/roles/opslab-d1-reader" ] || fail "role created in the wrong account"
}
test_role_drill_assumed_role_caller_uses_get_role() {
  use_day_stubs; export STUB_ARN=arn:aws:sts::444444444444:assumed-role/Admin/me
  mkdir -p "$STUB_ST/roles"; : > "$STUB_ST/roles/Admin"; echo '{}' > "$STUB_ST/roles/Admin.trust"
  rdrill create; assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_ST/roles/opslab-d1-reader.trust")" "arn:aws:iam::444444444444:role/Admin"
}

# ======== round 2: N3 Try-at-work guard, N2 false positives, I4 regex gaps, good-day simulation ========
# try_add LINE : insert LINE right after the first ```sh fence line of the Try at work section
try_add() {
  awk -v add="$1" '/^## Try at work/{t=1} t && /^```sh/ && !d {print; print add; d=1; next} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
}
try_reject() { mk; try_add "$1"; expect_fail 01 "tryatwork:"; }
try_accept() { mk; try_add "$1"; run_day 01; assert_status "$rc" 0 "$out"; assert_contains "$out" "PASS  tryatwork"; }
test_n3_and_chain_delete()          { try_reject 'aws sts get-caller-identity && aws iam delete-role --role-name x'; }
test_n3_semicolon_delete()          { try_reject 'aws iam list-roles; aws iam delete-role --role-name x'; }
test_n3_pipe_xargs_delete()         { try_reject 'aws iam list-roles --query Roles[].RoleName --output text | xargs -n1 aws iam delete-role --role-name'; }
test_n3_loop_do_delete()            { try_reject 'for r in a b; do aws iam delete-role --role-name $r; done'; }
test_n3_env_prefix_s3_rm()          { try_reject 'AWS_PROFILE=work aws s3 rm s3://b/x'; }
test_n3_env_wrapper_delete()        { try_reject 'env AWS_PROFILE=work aws iam delete-role --role-name x'; }
test_n3_subshell_delete()           { try_reject 'echo $(aws iam delete-role --role-name x)'; }
test_n3_backtick_delete()           { try_reject 'echo `aws iam delete-role --role-name x`'; }
test_n3_profile_before_service()    { try_reject 'aws --profile W iam delete-role --role-name x'; }
test_n3_secret_value()              { try_reject 'aws secretsmanager get-secret-value --secret-id x'; }
test_n3_ssm_with_decryption()       { try_reject 'aws ssm get-parameter --name x --with-decryption'; }
test_n3_s3_cp()                     { try_reject 'aws s3 cp s3://b/x .'; }
test_n3_s3api_get_object()          { try_reject 'aws s3api get-object --bucket b --key k out.txt'; }
test_n3_ecr_login_password()        { try_reject 'aws ecr get-login-password'; }
test_n3_curl_post()                 { try_reject 'curl -X POST https://example.com/x'; }
test_n3_unknown_command()           { try_reject 'rm -rf ~/.aws'; }
test_n3_backslash_continuation_delete() {
  mk; try_add 'aws iam \'
  awk '/^aws iam \\$/ && !d {print; print "  delete-role --role-name x"; d=1; next} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "tryatwork:"
}
test_n3_inline_delete_in_prose() {
  mk
  awk '/^## Try at work/{print; print ""; print "Then run `aws iam delete-role --role-name x` to clean up."; next} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "tryatwork:"
}
test_n3_accepts_read_only_forms() {
  mk
  try_add 'dig example.com'; try_add 'nslookup example.com'; try_add 'curl -I https://example.com'
  try_add 'aws s3 ls'; try_add 'aws sts get-caller-identity --profile WORK_PROFILE'
  try_add 'aws iam list-roles --query "Roles[].RoleName" --output text'
  try_add 'aws iam list-roles --output text | head -5'
  try_add 'export AWS_PROFILE=work'
  try_add 'aws ssm get-parameter --name /x/y'
  run_day 01; assert_status "$rc" 0 "$out"; assert_contains "$out" "PASS  tryatwork"
}
test_n3_accepts_backslash_continuation_read_only() {
  mk; try_add 'aws ec2 describe-vpcs \'
  awk '/^aws ec2 describe-vpcs \\$/ && !d {print; print "  --query Vpcs[].VpcId --output text"; d=1; next} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  run_day 01; assert_status "$rc" 0 "$out"
}

# N2: no false positives
test_n2_ids_only_whole_groups_or_4_4_4() {
  mk
  { echo "ports 8080 4096, years 2026, counts 1,2,3,4,5,6,7,8,9,10,11,12, a range 1234-5678, prices 0.0252 and 10.60.0.0/16,"
    echo "dates 2026-11-29 2027-01-31 2025-07-09 and the placeholders 111111111111 and 222222222222."; } >> "$OP_DIR/content/day01.md"
  run_day 01; assert_contains "$out" "PASS  ids"
}
test_n2_sed_i_empty_suffix_ok() { mk; printf '\n```sh\nsed -i '"''"' '"'"'s/a/b/'"'"' file.txt\nsed -i.bak '"'"'s/a/b/'"'"' file.txt\n```\n' >> "$OP_DIR/content/day01.md"; run_day 01; assert_contains "$out" "PASS  gnu"; }
test_n2_general_cause_words_ok() {
  mk; echo "Slowness is often caused by retries; the failure is usually visible in the log. The bug is in the app, the fix is a restart." >> "$OP_DIR/content/day01.md"
  run_day 01; assert_contains "$out" "PASS  faults"
}
test_n2_terraform_apply_in_warning_prose_ok() {
  mk; echo "Never run terraform apply directly in a layer; terraform workspace select is also off limits here." >> "$OP_DIR/content/day01.md"
  run_day 01; assert_contains "$out" "PASS  terraform"
}
test_n2_sentence_naming_nat_resource_ok() {
  mk; echo "The labs never create an aws_nat_gateway or an aws_eks_cluster, and nobody runs aws eks create-cluster here." >> "$OP_DIR/content/day01.md"
  run_day 01; assert_contains "$out" "PASS  forbidden"
}
test_n2_resource_block_nat_fails() { mk; printf 'resource "aws_nat_gateway" "x" {}\n' > "$OP_DIR/labs/day01/drill/lock/nat.tf"; expect_fail 01 "forbidden:"; }
test_n2_create_nat_command_fails() { mk; printf '\n```sh\naws ec2 create-nat-gateway --subnet-id s-1\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "forbidden:"; }

# I4 regex gaps
test_i4_terraform_flags_then_workspace_new() { mk; printf '\n```sh\nterraform -chdir=layers/base -no-color workspace new x\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"; }
test_i4_terraform_quoted_absolute_path() { mk; printf '\n```sh\n"/opt/homebrew/bin/terraform" apply\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"; }
test_i4_terraform_absolute_path_unquoted() { mk; printf '\n```sh\n/opt/homebrew/bin/terraform destroy\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"; }
test_i4_terraform_backslash_newline_apply() { mk; printf '\n```sh\nterraform \\\n  apply\n```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"; }
test_i4_double_backtick_terraform() { mk; printf '\nRun ``terraform apply`` now.\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"; }
test_i4_spoiler_blind_picks_external_id() { mk; printf '\nThe blind drill picks a wrong external id.\n' >> "$OP_DIR/labs/day01/README.md"; expect_fail 01 "faults:"; }
test_i4_html_comment_hides_section_text() {
  mk
  awk '/^## Core concepts$/{print; print "<!--"; c=1; next} c && /^## /{print "-->"; print; c=0; next} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "Core concepts"
}
test_i4_html_comment_hides_bad_command() {
  mk; printf '\n<!--\n```sh\nterraform apply\n```\n-->\n' >> "$OP_DIR/content/day01.md"; run_day 01; assert_contains "$out" "PASS  terraform"
}
test_i4_id_with_zero_width_space() { mk; printf 'id 1234\xe2\x80\x8b5678\xe2\x80\x8b9012 here\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "ids:"; }
test_i4_id_with_zero_width_inside_group() { mk; printf 'id 12345678\xe2\x80\x8b9012 here\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "ids:"; }
test_i4_id_with_nbsp_is_not_an_id() { mk; printf 'id 1234\xc2\xa05678\xc2\xa09012 here\n' >> "$OP_DIR/content/day01.md"; run_day 01; assert_contains "$out" "PASS  ids"; }
test_i4_id_dotted_is_not_an_id() { mk; echo "id 1234.5678.9012 here" >> "$OP_DIR/content/day01.md"; run_day 01; assert_contains "$out" "PASS  ids"; }
test_i4_id_double_space_is_not_an_id() { mk; echo "id 1234  5678  9012 here" >> "$OP_DIR/content/day01.md"; run_day 01; assert_contains "$out" "PASS  ids"; }
test_i4_raw_mutating_aws_in_script() { mk; printf '#!/usr/bin/env bash\naws iam delete-role --role-name x\n' > "$OP_DIR/labs/day01/raw.sh"; expect_fail 01 "require_account"; }
test_i4_guard_after_first_call() {
  mk; printf '#!/usr/bin/env bash\nterraform init\nrequire_account A\n' > "$OP_DIR/labs/day01/late.sh"; expect_fail 01 "before"
}
test_i4_guard_before_call_ok() {
  mk; printf '#!/usr/bin/env bash\nrequire_account A\nterraform init\n' > "$OP_DIR/labs/day01/good.sh"; run_day 01; assert_contains "$out" "PASS  terraform"
}
test_i4_heredoc_text_is_not_a_call() {
  mk; printf '#!/usr/bin/env bash\ncat <<'"'"'EOT'"'"'\naws iam delete-role is shown in usage\nterraform apply too\nEOT\n' > "$OP_DIR/labs/day01/usage.sh"; run_day 01; assert_contains "$out" "PASS  terraform"
}

# A new day written in good faith must pass: realistic prose, code, links, no false positives
mk_good_day() {
  mk
  local d=$OP_DIR/content/day05.md w=$OP_DIR/labs/day05
  mkdir -p "$w"
  {
    echo "# Day 5 — WAF"; echo
    echo "## Why this matters"; echo
    echo "A web ACL in front of CloudFront blocks bad requests before they reach the load balancer. Rolling it out in count mode first keeps real users safe while you read the logs."
    echo "Today you add the ACL in count mode, read what it would have blocked, and only then switch rules to block. About 12 requests per second is plenty for the drill; ports 8080 and 443 stay as they are."; echo
    echo "## Predict first"; echo
    echo "Write down which of your test requests the managed rules will flag, which one the rate rule will flag, and what you expect to see in the sampled requests after ten minutes of traffic."
    echo "Also write the log field that proves a request was counted and not blocked, before you run anything."; echo
    echo "## Core concepts"; echo
    i=0; while [ $i -lt 40 ]; do
      echo "Rule $i is evaluated in priority order. A count action records the match and lets the request go on, a block action ends the evaluation. The label added by a managed rule group can be matched by a later rule, which is how a narrow exception is written without turning the group off."
      echo; i=$((i+1))
    done
    echo "Never run terraform apply directly in a layer and never create an aws_nat_gateway here; the wrapper scripts check the account first. It is normal that costs grew by 3, 4 or 5 dollars while you read."; echo
    echo "## AWS guidance"; echo
    echo "Each recommendation below comes from the AWS page linked on its line. Read the page before you copy a setting, because defaults and quotas change and the page is the source, not this file."; echo
    echo "### Recommendations"; echo
    echo "1. Start every new rule in count mode ([WAF docs](https://docs.aws.amazon.com/waf/latest/developerguide/waf-chapter.html))."
    echo "2. Log to a destination you can query ([logging](https://docs.aws.amazon.com/waf/latest/developerguide/logging.html))."
    echo "3. Keep the managed group on and add a narrow exception ([rule groups](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-groups.html))."; echo
    echo "### Use cases"; echo
    echo "- Blocking a noisy client by rate ([rate rules](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-statement-type-rate-based.html))."
    echo "- Fixing a false positive without disabling the group ([labels](https://docs.aws.amazon.com/waf/latest/developerguide/waf-rule-label-match.html))."; echo
    echo "### Practice"; echo
    echo "- [WAF workshop](https://catalog.workshops.aws/waf-immersion-day/en-US)"
    echo "- [Knowledge-centre drill](https://repost.aws/knowledge-center/waf-block-http-requests-no-user-agent)"; echo
    echo "## Evidence map"; echo; echo "| Hop | Evidence | Command |"; echo "|---|---|---|"
    echo "| CloudFront to WAF | sampled requests | \`aws wafv2 get-sampled-requests\` |"
    echo "| WAF decision | log field action | see the lab |"; echo
    echo "## Lab"; echo
    echo "Details are in [the lab README](../labs/day05/README.md). Run from the labs directory. Later days continue in [Day 6](day06.md)."; echo
    echo '```sh'; echo "./up.sh day5"; echo "./tf.sh edge plan"; echo "sed -i '' 's/count/block/' out/notes.txt"; echo "dig +short example.com"; echo '```'; echo
    echo "Then compare the counts with the expected numbers (about 12 per second for 60 seconds, so 720 requests, give or take) and note the dates you ran it, for example 2026-12-01."; echo
    echo "## Exercises"; echo
    for k in 1 2 3 4; do
      echo "### Exercise $k — Read the sampled requests"; echo
      echo "Pick the three most frequent rule names in the sampled requests and say what each one would have done in block mode."; echo
      echo "**Hint:** sort the sampled requests by rule name before you count them."; echo
      echo "**Solution sketch:** the group name and the rule label are both in the record; count by label, then say block or allow for each of the three."; echo
    done
    echo "## Anti-patterns"; echo
    echo "- Switching a rule straight to block without reading the count logs first, which turns a false positive into an outage."
    echo "- Disabling a whole managed group to fix one noisy rule instead of writing a narrow exception for that rule."
    echo "- Protecting the distribution but leaving the origin reachable directly from the internet."; echo
    echo "## Try at work (read-only)"; echo
    echo "Follow your company policy first. Only read calls:"; echo
    echo '```sh'
    echo "aws wafv2 list-web-acls --scope REGIONAL --profile WORK_PROFILE"
    echo "aws wafv2 get-web-acl --name X --scope REGIONAL --id Y \\"
    echo "  --profile WORK_PROFILE"
    echo "dig +short example.com"; echo "curl -I https://example.com"
    echo '```'; echo
    echo "## With / without AI"; echo
    echo "Without AI: predictions and the first twenty minutes of the fault. With AI after your own attempt: review the rule order and ask for a second opinion on the exception."; echo
    echo "## Done when"; echo
    echo "- [ ] The ACL runs in count mode and you can show the log lines."
    echo "- [ ] One rule moved to block with evidence."
    echo "- [ ] The false positive is fixed narrowly and the group stays on."; echo
    echo "## Spaced review"; echo
    echo "- Which two policies does a role have, and which one does AssumeRole read?"
    echo "- What does -/+ mean in a plan, and what does +/- mean?"
    echo "- Which object in the bucket holds the state lock?"; echo
    echo "## Teardown"; echo
    echo "Run the steps in [teardown](../labs/day05/teardown.md); the ACL goes with edge, and \`./verify-teardown.sh --allow-edge\` must be clean."
  } > "$d"
  # keep it inside 250..450 lines: pad with plain paragraphs before Anti-patterns
  have=$(wc -l < "$d" | tr -d ' '); need=$((270 - have)); i=0
  if [ "$need" -gt 0 ]; then
    while [ $i -lt $((need / 2 + 1)) ]; do printf 'Extra paragraph %s in plain words.\n\n' "$i" >> "$d.pad"; i=$((i+1)); done
    awk -v pad="$d.pad" '/^## Anti-patterns$/ { while ((getline l < pad) > 0) print l } {print}' "$d" > "$d.t" && mv "$d.t" "$d"; rm -f "$d.pad"
  fi
  for f in README SOLUTION teardown; do
    { echo "# Day 5 $f"; echo
      i=0; while [ $i -lt 8 ]; do echo "Step $i: run the script from the labs directory and compare the output with the expected numbers in the day file, then write down what you saw."; i=$((i+1)); done; } > "$w/$f.md"
  done
}
test_new_good_day_has_no_false_positives() {
  mk_good_day
  run_day 05; assert_status "$rc" 0 "$out"; assert_contains "$out" "all checks passed"
  assert_contains "$out" "day06.md"
}

# ======== round 2: drill-tf.sh guard parity with tf.sh (I6) ========
test_drill_tf_refuses_lone_state_backup_with_resources() {
  use_day_stubs
  d=$SB/labs/day01/drill/import
  printf '{"version":4,"resources":[{"mode":"managed","type":"aws_iam_role","name":"imported","provider":"provider[\\"registry.terraform.io/hashicorp/aws\\"]","instances":[]}]}' > "$d/terraform.tfstate.backup"
  dtf import plan; assert_nonzero "$rc"; assert_contains "$out" "state backup"
  [ ! -s "$STUB_LOG.tf" ] || fail "terraform ran with a lone state backup"
}
test_drill_tf_lone_empty_backup_is_fine() {
  use_day_stubs
  d=$SB/labs/day01/drill/import
  printf '{"version":4,"resources":[]}' > "$d/terraform.tfstate.backup"
  dtf import plan; assert_status "$rc" 0 "$out"
}
test_drill_tf_ignores_ds_store_in_workspace_dir() {
  use_day_stubs
  d=$SB/labs/day01/drill/import; mkdir -p "$d/terraform.tfstate.d"; : > "$d/terraform.tfstate.d/.DS_Store"
  dtf import plan; assert_status "$rc" 0 "$out"
  mkdir -p "$d/terraform.tfstate.d/other"
  dtf import plan; assert_nonzero "$rc"; assert_contains "$out" "terraform.tfstate.d"
}
test_drill_tf_lock_init_keeps_no_color() {
  use_day_stubs
  dtf lock bucket-create
  dtf lock init -no-color; assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_LOG.tf")" "init -input=false -reconfigure"
  assert_contains "$(cat "$STUB_LOG.tf")" "-no-color"
}

# ======== round 3 (ruling R51): Try at work is a strict allow-list lint (tryscan.sh), fail closed ========
TRYSCAN=${TRYSCAN:-$TESTS_DIR/tryscan.sh}
# ts_fence: stdin lines wrapped in a ```sh fence -> tryscan; sets rc/out
ts_fence() { out=$( { echo '```sh'; cat; echo '```'; } | /bin/bash "$TRYSCAN" 2>&1) && rc=0 || rc=$?; }
ts_raw()   { out=$(/bin/bash "$TRYSCAN" 2>&1) && rc=0 || rc=$?; }
# every line of the heredoc is tested on its own
ts_each() { # ts_each EXPECT(reject|accept) ; lines on stdin
  local want=$1 l bad=
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    ts_fence < <(printf '%s\n' "$l")
    if [ "$want" = reject ] && [ "$rc" -eq 0 ]; then bad="$bad
  accepted: $l"; fi
    if [ "$want" = accept ] && [ "$rc" -ne 0 ]; then bad="$bad
  rejected: $l  ($out)"; fi
  done
  [ -z "$bad" ] || fail "tryscan miscategorised:$bad"
}
test_r51_rejects_mutating_and_unparsed_lines() {
  ts_each reject <<'Z'
aws ecs list-clusters; aws iam delete-role --role-name x
aws ecs list-clusters;aws iam delete-role --role-name x
aws ecs list-clusters && aws iam delete-role --role-name x
aws ecs list-clusters | xargs -I {} aws iam delete-role --role-name {}
aws ecs list-clusters | xargs sh -c 'aws iam delete-role --role-name $0'
for i in a; do aws iam delete-role --role-name $i; done
for r in a b; do aws ec2 describe-vpcs --region "$r"; done
while read r; do aws iam delete-role --role-name $r; done
if aws iam delete-role --role-name x; then echo ok; fi
until aws ec2 terminate-instances --instance-ids i; do true; done
FOO=1 AWS_PROFILE=w aws iam delete-role
env -i aws iam delete-role
  aws iam delete-role
"aws" iam delete-role
aws "iam" "delete-role"
aws iam "delete-role"
command aws iam delete-role
\aws iam delete-role
/opt/homebrew/bin/aws iam delete-role
aws --profile x ec2 terminate-instances --instance-ids i
aws --no-cli-pager ec2 terminate-instances
aws --cli-connect-timeout 5 ec2 terminate-instances
eval "aws iam delete-role"
bash -c 'aws iam delete-role'
echo "$(aws iam delete-role --role-name x)"
X="$(aws iam delete-role --role-name x)"
echo "`aws iam delete-role --role-name x`"
aws iam list-roles --query "$(aws iam delete-role --role-name x)"
echo 'aws iam delete-role --role-name x' | sh
echo aws iam delete-role | bash
aws iam list-roles |& xargs aws iam delete-role
aws iam list-roles & aws iam delete-role
cat <(aws iam delete-role)
{ aws iam delete-role; }
curl -I -X POST https://x
curl -I -XPOST https://x
curl -I --request=POST https://x
curl -d a=1 https://x
curl -I -da=1 https://x
curl -I --json '{}' https://x
curl https://x
curl -s -o /dev/null -D - https://example.com
aws secretsmanager batch-get-secret-value --secret-id-list x
aws secretsmanager get-secret-value --secret-id x
aws secretsmanager list-secrets
aws ssm get-parameters --names x --with-decryption
aws ssm get-parameter --name x --with-decryption
aws sso get-role-credentials --x
aws redshift get-cluster-credentials --x
aws dynamodb get-item --table-name x
aws s3api get-object --bucket b --key k out
aws s3 cp s3://b/x .
aws s3 sync . s3://b
aws s3 presign s3://b/x
aws ecr get-login-password
aws sts get-session-token
aws lambda invoke x
aws ecs execute-command --cluster x
aws sts assume-role --role-arn x
aws iam list-roles 2>&1; printf x | xargs -n 1 aws iam delete-role
case x in x) aws iam delete-role;; esac
function f { aws iam delete-role; }
f() { aws iam delete-role; }
alias a=aws
terraform plan
echo x
echo x # " ; aws iam delete-role "
aws iam list-roles --query 'it' ; aws iam delete-role --x "a
sort < x > ~/.aws/config
then time aws iam delete-role
read x < <(aws iam delete-role)
aws ec2 describe-vpc-endpoints --profile WORK_PROFILE > out.json
aws ec2 describe-vpcs --vpc-ids "$V" 2>/dev/null
aws ec2 describe-vpcs --query "Vpcs[?contains(Name, `x`)]"
aws ec2 describe-vpcs && true
aws ec2 describe-vpcs &
rm -rf ~/.aws
aws iam
delete-role --role-name x
aws ec2 describe-vpcs --query '
Vpcs[].VpcId'
Z
}
test_r51_accepts_read_only_lines() {
  ts_each accept <<'Z'
# a comment; with symbols & > ` is fine
aws ec2 search-transit-gateway-routes --transit-gateway-route-table-id X --filters Name=state,Values=active
aws elbv2 describe-load-balancers --query "LoadBalancers[?Type=='network']" | grep opslab
aws elbv2 describe-load-balancers --query "LoadBalancers[?Type=='network'].[LoadBalancerName,DNSName]" --output table
aws logs filter-log-events --log-group-name x
command -v aws
aws --version
aws configure list
export AWS_PROFILE=WORK_PROFILE
aws ec2 describe-vpc-endpoints --filters 'Name=service-name,Values=x' | jq '.VpcEndpoints[] | .State'
aws ec2 describe-transit-gateway-attachments # what is attached; who owns it
aws iam list-roles --query 'Roles[?contains(RoleName, `x`)]'
aws elbv2 describe-load-balancers --query 'LoadBalancers[?Type==`network`].[A,B]'
aws wafv2 get-sampled-requests --web-acl-arn X --rule-metric-name Y --scope CLOUDFRONT --max-items 10
aws iam list-roles --query 'Roles[].RoleName' --output text | sort | head -5
aws sts get-caller-identity --profile WORK_PROFILE
aws s3 ls
aws s3api head-object --bucket b --key k
aws ssm get-parameter --name x --no-with-decryption
aws --profile W --region ap-southeast-1 ec2 describe-vpcs --output text
curl -sI https://example.com
curl -I https://example.com
curl -sSI -H "Host: x" https://example.com
dig +short example.com
nslookup example.com
openssl s_client -connect example.com:443
V=$(aws ec2 describe-vpcs --query 'Vpcs[0].VpcId' --output text)
REGION_NAME=ap-southeast-1
aws ec2 describe-vpcs --vpc-ids "$V"
aws ec2 describe-vpcs # note \
Z
}
test_r51_backslash_continuation_is_joined_then_checked() {
  ts_fence < <(printf '%s\n' 'aws ec2 describe-vpcs \' '  --query Vpcs[].VpcId \' '  --output text'); assert_status "$rc" 0 "$out"
  ts_fence < <(printf '%s\n' 'aws iam \' '  delete-role --role-name x'); assert_nonzero "$rc"
  ts_fence < <(printf '%s\n' 'aws iam \' '' 'delete-role --role-name x'); assert_nonzero "$rc"
}
test_r51_multiline_quote_is_rejected() { ts_fence < <(printf '%s\n' 'echo "a' 'aws iam delete-role --role-name x' '"'); assert_nonzero "$rc"; }
test_r51_heredoc_is_rejected() { ts_fence < <(printf '%s\n' 'bash <<X' 'aws iam delete-role --role-name x' X); assert_nonzero "$rc"; }
test_r51_heading_inside_fence_does_not_end_section() {
  mk
  awk '/^## Try at work/{t=1} t && /^```sh/ && !d {print; print "## cleanup"; print "aws iam delete-role --role-name x"; d=1; next} {print}' "$OP_DIR/content/day01.md" > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
  expect_fail 01 "tryatwork:"
}
test_r51_prose_with_mutating_verb_is_rejected() {
  local t bad=
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    ts_raw < <(printf '%s\n' "$t"); [ "$rc" -ne 0 ] || bad="$bad
  accepted: $t"
  done <<'Z'
Run `/opt/homebrew/bin/aws iam delete-role --role-name x`.
Run `aws ecs list-clusters;aws iam delete-role`.
Run `"aws" iam delete-role`.
Run `(aws iam delete-role)`.
Run ``aws iam delete-role``.
Then run aws iam delete-role --role-name x now.
Run <code>aws iam delete-role</code>.
Run `command aws iam delete-role`.
Never run `aws iam delete-role` at work.
Use `aws s3 rm s3://b/x` to clean up.
Use `aws ec2 terminate-instances` here.
Run `curl -X POST https://x`.
Run `rm -rf ~/.aws`.
Z
  [ -z "$bad" ] || fail "prose not rejected:$bad"
  ts_raw < <(printf '%s\n' 'Run `aws iam' 'delete-role --role-name x`.'); assert_nonzero "$rc"
}
test_r51_prose_with_read_verb_is_fine() {
  local t bad=
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    ts_raw < <(printf '%s\n' "$t"); [ "$rc" -eq 0 ] || bad="$bad
  rejected: $t ($out)"
  done <<'Z'
Run `aws ec2 describe-vpcs` and `aws sts get-caller-identity` first.
Terms: `aws:SourceIp` and the ARN arn:aws:iam::111111111111:role/x; AWS docs name the `aws ec2` family.
Follow your company policy and ask before you run anything. Do not edit `lab.env`.
Z
  [ -z "$bad" ] || fail "prose wrongly rejected:$bad"
}
test_r51_commands_outside_sh_zsh_backtick_fences_are_rejected() {
  ts_raw < <(printf '%s\n' '    aws iam describe-vpcs'); assert_nonzero "$rc"
  ts_raw < <(printf '%s\n' '> ```sh' '> aws ec2 describe-vpcs' '> ```'); assert_nonzero "$rc"
  ts_raw < <(printf '%s\n' '1. do' '' '   ```sh' '   aws ec2 describe-vpcs' '   ```'); assert_nonzero "$rc"
  ts_raw < <(printf '%s\n' '~~~sh' 'aws ec2 describe-vpcs' '~~~'); assert_nonzero "$rc"
  ts_raw < <(printf '%s\n' '<pre>' 'aws ec2 describe-vpcs' '</pre>'); assert_nonzero "$rc"
  ts_raw < <(printf '%s\n' '```' 'aws ec2 describe-vpcs' '```'); assert_nonzero "$rc" "(round 4: an unlabelled fence is an error)"
}
test_r51_json_text_hcl_fences_are_not_parsed() {
  ts_raw < <(printf '%s\n' '```json' '{"Effect":"Allow","Principal":"*","Action":"aws:*"}' '```'); assert_status "$rc" 0 "$out"
  ts_raw < <(printf '%s\n' '```text' 'Vpcs: 3 found' '```'); assert_status "$rc" 0 "$out"
  ts_raw < <(printf '%s\n' '```hcl' 'resource "aws_vpc" "x" { cidr_block = "10.0.0.0/16" }' '```'); assert_status "$rc" 0 "$out"
}
test_r51_zsh_fence_is_parsed_too() { ts_raw < <(printf '%s\n' '```zsh' 'aws iam delete-role --role-name x' '```'); assert_nonzero "$rc"; ts_raw < <(printf '%s\n' '```zsh' 'aws iam list-roles' '```'); assert_status "$rc" 0 "$out"; }
test_r51_day_checker_uses_tryscan_end_to_end() {
  mk; try_add 'aws iam list-roles; aws iam delete-role --role-name x'; expect_fail 01 "tryatwork:"
  mk; try_add 'aws iam list-roles | grep opslab'; run_day 01; assert_contains "$out" "PASS  tryatwork"
}

# ---- R51 (3) terraform trailing boundary and -chdir with spaces ----
tf_reject() { mk; printf '\n```sh\n%s\n```\n' "$1" >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"; }
test_r51_tf_semicolon()     { tf_reject 'terraform apply;'; }
test_r51_tf_subshell()      { tf_reject '(terraform apply)'; }
test_r51_tf_ampersand()     { tf_reject 'terraform apply&'; }
test_r51_tf_pipe()          { tf_reject 'terraform apply|cat'; }
test_r51_tf_quoted_verb()   { tf_reject 'terraform "apply"'; }
test_r51_tf_chdir_quoted_space() { tf_reject 'terraform -chdir="a b" apply'; }
test_r51_tf_chdir_separate_value() { tf_reject 'terraform -chdir layers apply'; }
test_r51_tf_env_prefix()    { tf_reject 'TF_IN_AUTOMATION=1 terraform apply'; }
test_r51_tf_indented_prose_block_is_not_special() { mk; printf '\nNever run terraform apply here; use ./tf.sh.\n' >> "$OP_DIR/content/day01.md"; run_day 01; assert_contains "$out" "PASS  terraform"; }

# ---- R51 (4) false positives and what must still fail ----
test_r51_ids_dash_only_and_uuids() {
  mk
  { echo "UUID 123e4567-e89b-12d3-a456-426614174000 and WAF id a1b2c3d4-5678-90ab-cdef-123456789012."
    echo "Spaced 1234 5678 9012, dotted 1234.5678.9012, epoch 1764374400, ms 1700000000000, tag 202611291200, ports 8080 8443."
    echo "ARN arn:aws:elasticloadbalancing:ap-southeast-1:111111111111:loadbalancer/app/x/1234567890123456"; } >> "$OP_DIR/content/day01.md"
  run_day 01; assert_contains "$out" "PASS  ids"
}
test_r51_ids_dashed_still_fail() { mk; echo "id 1234-5678-9012 here" >> "$OP_DIR/content/day01.md"; expect_fail 01 "ids:"; mk; printf 'id 1234\xe2\x80\x91\x35678\xe2\x80\x939012 x\n' | sed 's/\x35678/5678/' >> "$OP_DIR/content/day01.md"; }
test_r51_ids_whole_group_with_zero_width_fails() { mk; printf 'id 12345678\xe2\x80\x8b9012 here\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "ids:"; }
test_r51_harmless_spoiler_words_pass() {
  mk
  { echo "Find the root cause yourself before opening SOLUTION.md."
    echo "The fault is injected by ./fault.sh 7."
    echo "The break is 10 minutes."
    echo "The blind drill changes one thing; check the listener first."
    echo "A hidden header is set: CloudFront sets it and the security group checks the prefix list."
    echo "Cause: unknown until you look at the logs."; } >> "$OP_DIR/labs/day01/README.md"
  run_day 01; assert_contains "$out" "PASS  faults"
}
test_r51_prose_stating_the_change_fails() {
  local t
  for t in "The drill removes the principal from the trust policy." "The blind drill picks a wrong external id." "The blind drill swaps the principal." "The fault is the principal in the trust policy." "Root cause: the external id." "What was broken: the trust policy lost the principal."; do
    mk; printf '\n%s\n' "$t" >> "$OP_DIR/labs/day01/README.md"; run_day 01; assert_nonzero "$rc" "$t"; assert_contains "$out" "faults:"
  done
}

# ---- R51 (5) docs wording ----
test_r51_docs_no_alb_self_signed_certificate_promise() {
  real=$(cd "$LABS_DIR/.." && pwd)
  ! /usr/bin/grep -nEi 'self-signed (cert|certificate) on the ALB' "$real/README.md" "$real/content/day00.md" || fail "a self-signed certificate on the ALB is still promised"
  /usr/bin/grep -q 'openssl' "$real/content/day00.md" || fail "day00 does not mention the local openssl drill"
  /usr/bin/grep -q 'openssl' "$real/README.md" || fail "README does not mention the local openssl drill"
}
test_r51_docs_readme_day4_outcome_and_certificates() {
  real=$(cd "$LABS_DIR/.." && pwd)
  /usr/bin/grep -E '^\| 4 \|' "$real/README.md" | /usr/bin/grep -q 'forwarded-header' || fail "README Day 4 outcome lacks the forwarded-header drill"
  ! /usr/bin/grep -q 'Two regional certificates with the same domain' "$real/README.md" || fail "README still says two regional certificates with the same domain"
}
test_r51_docs_day01_passrole_not_day2() {
  real=$(cd "$LABS_DIR/.." && pwd)
  ! /usr/bin/grep -q 'You meet this on Day 2' "$real/content/day01.md" || fail "Day 1 still says you meet PassRole on Day 2"
}

# ======== round 4: C1 sentinel, I1 fences, I2 inline code, I3 credential reads, I4 terraform fences, M1/M3/M4 ========
# mk_tools: a private copy of the checker pair, so that tryscan.sh can be broken without touching the real one
mk_tools() { mk; mkdir -p "$SB/tools"; cp "$DAY_SH" "$SB/tools/day.sh"; cp "$TRYSCAN" "$SB/tools/tryscan.sh"; cp "$TESTS_DIR/r54scan.sh" "$SB/tools/r54scan.sh"; DAY_SH=$SB/tools/day.sh; }
# try_line TEXT: put TEXT on a line of its own (prose) at the top of the Try at work section; TEXT may hold printf escapes
try_line() {
  { awk '{print} /^## Try at work/{exit}' "$OP_DIR/content/day01.md"; printf '\n'; printf "$1"; printf '\n\n'
    awk 'on{print} /^## Try at work/{on=1}' "$OP_DIR/content/day01.md"; } > "$OP_DIR/t" && mv "$OP_DIR/t" "$OP_DIR/content/day01.md"
}
ts_prose_each() { # ts_prose_each EXPECT ; each stdin line is a paragraph of its own
  local want=$1 l bad=
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    ts_raw < <(printf '%s\n' "$l")
    if [ "$want" = reject ] && [ "$rc" -eq 0 ]; then bad="$bad
  accepted: $l"; fi
    if [ "$want" = accept ] && [ "$rc" -ne 0 ]; then bad="$bad
  rejected: $l  ($out)"; fi
  done
  [ -z "$bad" ] || fail "tryscan miscategorised prose:$bad"
}
# C1
test_r4_c1_private_copy_passes()    { mk_tools; run_day 01; assert_status "$rc" 0 "$out"; }
test_r4_c1_tryscan_missing()        { mk_tools; rm "$SB/tools/tryscan.sh"; expect_fail 01 "tryatwork:"; }
test_r4_c1_tryscan_unreadable()     { mk_tools; chmod 000 "$SB/tools/tryscan.sh"; expect_fail 01 "tryatwork:"; }
test_r4_c1_tryscan_empty()          { mk_tools; : > "$SB/tools/tryscan.sh"; expect_fail 01 "tryatwork:"; }
test_r4_c1_tryscan_syntax_error()   { mk_tools; echo 'if then (' > "$SB/tools/tryscan.sh"; expect_fail 01 "tryatwork:"; }
test_r4_c1_tryscan_rc1_no_output()  { mk_tools; printf 'cat >/dev/null\nexit 1\n' > "$SB/tools/tryscan.sh"; expect_fail 01 "tryatwork:"; }
test_r4_c1_sentinel_but_rc1()       { mk_tools; printf 'n=$(wc -l | tr -d " ")\necho "TRYSCAN-OK $n"\nexit 1\n' > "$SB/tools/tryscan.sh"; expect_fail 01 "tryatwork:"; }
test_r4_c1_sentinel_wrong_count()   { mk_tools; printf 'cat >/dev/null\necho "TRYSCAN-OK 1"\n' > "$SB/tools/tryscan.sh"; expect_fail 01 "tryatwork:"; }
test_r4_c1_rc0_without_sentinel()   { mk_tools; printf 'cat >/dev/null\nexit 0\n' > "$SB/tools/tryscan.sh"; expect_fail 01 "tryatwork:"; }
test_r4_c1_broken_awk_program()     { mk_tools; sed "s/awk '\$/awk 'function (/" "$TRYSCAN" > "$SB/tools/tryscan.sh"; ! cmp -s "$TRYSCAN" "$SB/tools/tryscan.sh" || fail "not broken"; expect_fail 01 "tryatwork:"; }
test_r4_c1_awk_exit_2() {           # only the scanner's awk is broken; the rest of day.sh still works
  mk_tools; printf '#!/bin/bash\ncase "$*" in *check_openssl*) exit 2 ;; esac\nexec /usr/bin/awk "$@"\n' > "$SB/bin/awk"; chmod +x "$SB/bin/awk"
  expect_fail 01 "tryatwork:"
}
test_r4_c1_invalid_utf8_does_not_hide_a_command() {
  ts_raw < <(printf 'caf\351 text\n\n```sh\naws iam delete-role --role-name x\n```\n'); assert_nonzero "$rc"; assert_contains "$out" "delete-role"
  mk; export LC_ALL=en_US.UTF-8; try_line 'caf\351\n\n```sh\naws iam delete-role --role-name x\n```'; expect_fail 01 "tryatwork:"
}
test_r4_c1_invalid_utf8_fails_the_day() { mk; try_line 'caf\351 text'; expect_fail 01 "bytes:"; }
test_r4_m4_nul_byte_is_rejected() {
  ts_raw < <(printf 'plain\000 text\n'); assert_nonzero "$rc"
  mk; try_line 'plain\000 text'; expect_fail 01 "bytes:"
}
test_r4_c1_clean_scan_prints_the_sentinel() { ts_raw < <(printf 'a\nb\nc\n'); assert_status "$rc" 0; assert_eq "$out" "TRYSCAN-OK 3"; }
# I1
test_r4_i1_other_fence_openers_are_errors() {
  local o c bad=
  for o in '```bash' '```shell' '```console' '```SH' '```Text' '```sh title=x' '```text title=x' '```' '````sh' '````text' '~~~' '~~~text' '  ```text' '   ```sh' '    ```' '> ```text' '- ```text' '1. ```text'; do
    c=$(printf '%s' "$o" | sed -e 's/[a-zA-Z=1.].*$//' -e 's/^[->]* //'); case "$o" in '~'*) c='~~~' ;; '````'*) c='````' ;; *) c='```' ;; esac
    ts_raw < <(printf '%s\n' "$o" 'ls' "$c"); [ "$rc" -ne 0 ] || bad="$bad [$o]"
  done
  [ -z "$bad" ] || fail "opener accepted:$bad"
}
test_r4_i1_commonmark_close() {
  ts_raw < <(printf '%s\n' '```text' 'x' '````' '```sh' 'aws iam delete-role --role-name x' '```'); assert_nonzero "$rc" "(a longer run closes)"
  ts_raw < <(printf '%s\n' '```text' 'x' '   ```  ' '' 'Run `aws iam delete-role`.'); assert_nonzero "$rc" "(an indented run closes)"
  ts_raw < <(printf '%s\n' '```sh' 'aws ec2 describe-vpcs' '````' 'Prose after it.'); assert_status "$rc" 0 "$out"
  ts_raw < <(printf '%s\n' '```text' '~~~' '``` x' '    ```' '```'); assert_status "$rc" 0 "only a real closer closes: $out"
}
test_r4_i1_unclosed_fences_are_errors() {
  ts_raw < <(printf '%s\n' '```text' 'x'); assert_nonzero "$rc"
  ts_raw < <(printf '%s\n' '```json' '{}'); assert_nonzero "$rc"
  ts_raw < <(printf '%s\n' '```sh' 'aws ec2 describe-vpcs'); assert_nonzero "$rc"
  ts_raw < <(printf '%s\n' '```sh' 'aws ec2 describe-vpcs \'); assert_nonzero "$rc"
}
test_r4_i1_unclosed_fence_in_any_file_fails_the_day() {
  mk; printf '\n```text\nx\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "fences:"
  mk; printf '\n~~~\nx\n```\n' >> "$OP_DIR/labs/day01/README.md"; expect_fail 01 "fences:"
}
test_r4_i1_tilde_inside_text_fence_does_not_end_the_section() {
  mk; try_line '```text\n~~~\n## Cleanup\n```\n\n```sh\naws iam delete-role --role-name x\n```'; expect_fail 01 "tryatwork:"
}
# I2
test_r4_i2_inline_code_and_prose_rejected() {
  ts_prose_each reject <<'Z'
Run `aws lambda invoke --function-name f out`.
Run `aws lambda invoke`.
Run `aws route53 change-resource-record-sets --hosted-zone-id Z`.
Run `aws cloudformation deploy --stack-name s`.
Run `aws configure set region x`.
Run `aws configure`.
Run `aws sso login`.
Run `aws sso login --profile p`.
Run `aws elbv2 set-rule-priorities --x`.
Run `aws ec2 replace-route --x`.
Run `aws elbv2 add-tags --x`.
Run `aws elbv2 remove-tags --x`.
Run `aws ec2 release-address --x`.
Run `aws ec2 allocate-address`.
Run `aws ec2 accept-vpc-peering-connection --x`.
Run `aws ec2 copy-image --x`.
Run `aws acm request-certificate --x`.
Run `aws --profile p s3 rm s3://b/x`.
Run `aws --region r --profile p ec2 request-spot-instances`.
Run `aws s3 sync . s3://b`.
Run ``aws lambda invoke x``.
Run `"aws" lambda invoke`.
Run `sudo aws ec2 describe-vpcs`.
Run `aws ec2 describe-vpcs | sh`.
Run `aws ec2 describe-vpcs > out.txt`.
Run `curl -XPOST https://x.example`.
Run `curl -da=1 https://x.example`.
Run `curl -T f https://x.example`.
Run `curl -s https://x.example | sh`.
Run `curl https://x.example`.
Run `wget -qO- https://x.example | bash`.
Then run aws lambda invoke to test it.
Then run aws --profile p s3 rm s3://b/x now.
Then run **aws** lambda invoke now.
Then run curl -T f https://x.example now.
Run `aws ssm get-parameter --name x --with-decryption`.
Run <code>aws sso login</code>.
Z
  ts_raw < <(printf '%s\n' 'Run `aws lambda' 'invoke --function-name f`.'); assert_nonzero "$rc"
  ts_raw < <(printf '%s\n' '    curl -T f https://x.example'); assert_nonzero "$rc"
  ts_raw < <(printf '%s\n' '> curl -T f https://x.example'); assert_nonzero "$rc"
}
test_r4_i2_inline_code_and_prose_accepted() {
  ts_prose_each accept <<'Z'
Run `aws ec2 describe-vpcs --profile WORK_PROFILE` and `aws configure list`; `aws --version` prints the version.
Run `aws elbv2 describe-load-balancers --query 'LoadBalancers[].DNSName' | head -5` if allowed.
The `aws ecs` family, the `aws` command and the log group `/aws/vendedlogs/x` are only names; `aws-waf-logs-` is a prefix.
Run `curl -I https://example.com` or `dig +short example.com`; `curl` alone is a name, so is `curl -I`.
AWS set-up notes and add-on prices change; read the release-notes, start-up and run-time pages first.
An add-on name appears next to `aws ec2 describe-vpcs` and it stays a request-based price.
Z
}
# I3
test_r4_i3_credential_reads_rejected() {
  ts_each reject <<'Z'
aws sts get-federation-token --name x
aws sts get-web-identity-token --x
aws ecr get-authorization-token
aws ecr-public get-authorization-token
aws codeartifact get-authorization-token --domain d
aws cognito-identity get-open-id-token --identity-id x
aws apigateway get-api-keys --include-values
aws apigateway get-api-key --api-key k --include-value
aws lightsail get-instance-access-details --instance-name x
aws ssm get-parameter-history --name x
aws iam get-credential-report
aws sagemaker get-cluster-credential --x
aws ssm get-parameter --name x "--with-decryption"
aws ssm get-parameter --name x '--with-decryption'
aws ssm get-parameter --name x --with-"decryption"
aws ssm get-parameter --name x --with-decryption=true
aws ec2 describe-vpcs "--cli-input-json" x
aws secretsmanager get-"secret"-value --x
Z
}
# M3
test_r4_m3_pipe_filter_output_flags_rejected() {
  ts_each reject <<'Z'
aws ec2 describe-vpcs | sort -o out.txt
aws ec2 describe-vpcs | sort -uo out.txt
aws ec2 describe-vpcs | sort -oout.txt
aws ec2 describe-vpcs | sort "-o" out.txt
aws ec2 describe-vpcs | sort -"o" out.txt
aws ec2 describe-vpcs | sort --output out.txt
aws ec2 describe-vpcs | sort --output=out.txt
aws ec2 describe-vpcs | sort --compress-program=sh
aws ec2 describe-vpcs | sort --compress-program sh
aws ec2 describe-vpcs | jq -f prog.jq
aws ec2 describe-vpcs | grep -f patterns
aws ec2 describe-vpcs | less -o log
aws ec2 describe-vpcs | less -O log
aws ec2 describe-vpcs | uniq - out.txt
aws ec2 describe-vpcs --endpoint-url https://x.example
aws --endpoint-url https://x.example ec2 describe-vpcs
aws --endpoint-url=https://x.example ec2 describe-vpcs
aws ec2 describe-vpcs "--endpoint-url" https://x.example
Z
}
# M4
test_r4_m4_sequential_quotes() {
  ts_each reject <<'Z'
aws ec2 describe-vpcs --query "it's `aws iam delete-role` it's"
aws ec2 describe-vpcs --query "'$(aws iam delete-role)'"
aws ec2 describe-vpcs --query "a'b" ; aws iam delete-role --x "c'd"
aws ec2 describe-vpcs --query 'a"b' ; aws iam delete-role --x 'c"d'
aws ec2 describe-vpcs --query "a\" ; aws iam delete-role --x \"b"
aws ec2 describe-vpcs --query "it's
Z
  ts_each accept <<'Z'
aws ec2 describe-vpcs --query "it's fine"
aws ec2 describe-vpcs --query 'a "b" `c` $(d) | ; e'
aws ec2 describe-vpcs --query "a # b" # don't worry
aws elbv2 describe-load-balancers | grep "a|b" | sort -u | uniq -c
aws ec2 describe-vpcs --output json | jq -r '.Vpcs[].VpcId' | tail -n 3
Z
}
# I4
tf_fence_reject() { mk; printf '\n%b\n' "$1" >> "$OP_DIR/content/day01.md"; expect_fail 01 "terraform:"; }
test_r4_i4_fence_upper_sh()         { tf_fence_reject '```SH\nterraform apply\n```'; }
test_r4_i4_fence_info_string()      { tf_fence_reject '```sh title=x\nterraform apply\n```'; }
test_r4_i4_command_in_info_string() { tf_fence_reject '```sh terraform apply\nls\n```'; }
test_r4_i4_fence_text_with_info()   { tf_fence_reject '```text title=x\nterraform apply\n```'; }
test_r4_i4_fence_other_label()      { tf_fence_reject '```yaml\nterraform apply\n```'; }
test_r4_i4_fence_four_backticks()   { tf_fence_reject '````sh\n```\nterraform apply\n```\n````'; }
test_r4_i4_fence_tilde()            { tf_fence_reject '~~~fish\nterraform apply\n~~~'; }
test_r4_i4_fence_indented_text()    { tf_fence_reject '  ```text\n  terraform apply\n  ```'; }
test_r4_i4_shell_after_odd_text_fence() { tf_fence_reject '```text\n~~~\n```\n\n```sh\nterraform apply\n```'; }
test_r4_i4_quoted_or_listed_fence_is_an_error() {
  mk; printf '\n> ```sh\n> terraform apply\n> ```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "fences:"
  mk; printf '\n- ```sh\n  terraform apply\n  ```\n' >> "$OP_DIR/content/day01.md"; expect_fail 01 "fences:"
}
test_r4_i4_output_labels_stay_data() {
  mk; printf '\n```text\nrun "terraform apply" to continue: terraform apply\n```\n\n```json\n{"c":"terraform apply"}\n```\n\n```hcl\n# terraform apply\n```\n' >> "$OP_DIR/content/day01.md"
  run_day 01; assert_contains "$out" "PASS  terraform"
}
# M1
test_r4_m1_spoilers_fail() {
  local t
  for t in "Here the root cause is the external id." "Why it breaks: the principal." "The hidden change sets the route table wrong." "The blind fault chooses the listener on port 81."; do
    mk; printf '\n%s\n' "$t" >> "$OP_DIR/labs/day01/README.md"; run_day 01; assert_contains "$out" "FAIL  faults:"
  done
}
test_r4_readme_day_files_line_is_not_stale() {
  ! /usr/bin/grep -q 'day files are not written yet' "$LABS_DIR/../README.md" || fail "README still says the day files are not written"
}

# ======== round 5: the gnu check keeps shell fences that carry an info string ========
gnu_fence_reject() { mk; printf '\n%b\n' "$1" >> "$OP_DIR/content/day01.md"; expect_fail 01 "FAIL  gnu:"; }
test_r5_gnu_sh_with_info_string()   { gnu_fence_reject '```sh title=x\nreadlink -f x\n```'; }
test_r5_gnu_bash_with_attributes()  { gnu_fence_reject '```bash {1}\ndate -d yesterday\n```'; }
test_r5_gnu_shell_session()         { gnu_fence_reject '```shell-session\nreadlink -f x\n```'; }
