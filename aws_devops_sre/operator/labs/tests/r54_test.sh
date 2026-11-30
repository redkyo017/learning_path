# Tests for the R54 check in tests/day.sh and tests/r54scan.sh: a "#" comment (full-line or trailing) in a pasteable shell fence fails.
# macOS interactive zsh does not treat "#" as a comment, so a pasted comment becomes arguments or an open quote.
DAY_SH=${DAY_SH:-$TESTS_DIR/day.sh}
R54_SCAN=${R54_SCAN:-$TESTS_DIR/r54scan.sh}

# fixture: real Day 0 content and lab files, plus the repo-level READMEs that Day 0 also checks
r54_mk() {
  local real; real=$(cd "$LABS_DIR/.." && pwd)
  OP_DIR=$SB/op; export OP_DIR
  mkdir -p "$OP_DIR/content" "$OP_DIR/labs/layers"
  cp "$real"/*.md "$OP_DIR/"
  cp "$real"/content/day00.md "$OP_DIR/content/"
  cp -R "$real/labs/day00" "$OP_DIR/labs/"
  cp -R "$real/labs/lib" "$OP_DIR/labs/lib"
  local d
  for d in "$real"/labs/layers/*/; do mkdir -p "$OP_DIR/labs/layers/$(basename "$d")"; cp "$d/README.md" "$OP_DIR/labs/layers/$(basename "$d")/"; done
}
r54_run() { out=$(/bin/bash "$DAY_SH" 00 2>&1) && rc=0 || rc=$?; }
r54_add() { printf '\n%s\n' "$2" >> "$OP_DIR/$1"; }   # r54_add FILE TEXT
r54_expect_fail() { r54_run; assert_nonzero "$rc" "(checker accepted a # comment)"; assert_contains "$out" "r54:"; }
r54_expect_pass() { r54_run; assert_status "$rc" 0 "$out"; assert_contains "$out" "r54: no # comments"; }
# scan one snippet directly: r54_scan 'fence text' -> sets out, rc
r54_scan() { printf '%s\n' "$1" > "$SB/snip.md"; out=$(/bin/bash "$R54_SCAN" "$SB/snip.md" 2>&1) && rc=0 || rc=$?; }

test_r54_real_tree_passes() { r54_mk; r54_expect_pass; }

# ---- rejects: every shell-ish label, full-line and trailing, in every place that is checked ----
test_r54_full_line_comment_in_sh_fence_in_day_file_fails() { r54_mk; r54_add content/day00.md $'```sh\n# do this first\nls\n```'; r54_expect_fail; }
test_r54_trailing_comment_in_zsh_fence_fails() { r54_mk; r54_add content/day00.md $'```zsh\nls   # list\n```'; r54_expect_fail; }
test_r54_comment_in_bash_fence_fails() { r54_mk; r54_add content/day00.md $'```bash\nls # list\n```'; r54_expect_fail; }
test_r54_comment_in_shell_fence_fails() { r54_mk; r54_add content/day00.md $'```shell\nls # list\n```'; r54_expect_fail; }
test_r54_comment_in_unlabelled_fence_fails() { r54_mk; r54_add content/day00.md $'```\nls # list\n```'; r54_expect_fail; }
test_r54_comment_in_console_fence_fails() { r54_mk; r54_add content/day00.md $'```console\n$ ls # list\n```'; r54_expect_fail; }
test_r54_comment_in_lab_readme_fails() { r54_mk; r54_add labs/day00/README.md $'```sh\nls # list\n```'; r54_expect_fail; }
test_r54_comment_in_lab_teardown_fails() { r54_mk; r54_add labs/day00/teardown.md $'```sh\nls # list\n```'; r54_expect_fail; }
test_r54_comment_in_lab_solution_fails() { r54_mk; r54_add labs/day00/SOLUTION.md $'```sh\nls # list\n```'; r54_expect_fail; }
test_r54_comment_in_operator_readme_fails() { r54_mk; r54_add README.md $'```sh\nls # list\n```'; r54_expect_fail; }
test_r54_comment_in_layer_readme_fails() { r54_mk; r54_add labs/layers/base/README.md $'```sh\nls # list\n```'; r54_expect_fail; }
test_r54_comment_after_pipe_and_semicolon_fails() { r54_mk; r54_add content/day00.md $'```sh\nls |# x\n```'; r54_expect_fail; r54_mk; r54_add content/day00.md $'```sh\nls;# x\n```'; r54_expect_fail; }
test_r54_comment_after_quoted_text_fails() { r54_mk; r54_add content/day00.md $'```sh\necho "a # b" # c\n```'; r54_expect_fail; }
test_r54_comment_after_heredoc_ends_fails() { r54_mk; r54_add content/day00.md $'```sh\ncat <<EOF\nx\nEOF\nls # c\n```'; r54_expect_fail; }
test_r54_comment_inside_tilde_fence_fails() { r54_mk; r54_add content/day00.md $'~~~sh\nls # c\n~~~'; r54_expect_fail; }
test_r54_report_names_the_file_and_line() { r54_mk; r54_add content/day00.md $'```sh\nls # list\n```'; r54_run; assert_contains "$out" "content/day00.md"; assert_contains "$out" "ls # list"; }
test_r54_scanner_rejects_directly() { r54_scan $'```sh\n# x\n```'; assert_nonzero "$rc"; r54_scan $'```sh\nls\n```'; assert_status "$rc" 0 "$out"; assert_contains "$out" "R54-OK"; }

# ---- accepts: output fences, data, and "#" that is not a comment start ----
test_r54_accepts_hash_in_text_json_hcl_output_fences() {
  r54_mk
  r54_add content/day00.md $'```text\n# heading in output\n```\n\n```json\n{"a": "# b"}\n```\n\n```hcl\n# terraform comment\n```'
  r54_expect_pass
}
test_r54_accepts_hash_in_other_labelled_fences() {
  r54_mk
  r54_add content/day00.md $'```yaml\n# c\na: 1 # d\n```\n\n```python\n# c\n```\n\n```tf\n# c\n```\n\n```diff\n# c\n```\n\n```markdown\n# c\n```'
  r54_expect_pass
}
test_r54_accepts_hash_in_prose_and_inline_code() { r54_mk; r54_add content/day00.md $'A line with `# not code` and a # in prose.\n\n# A heading-like line outside a fence'; r54_expect_pass; }
test_r54_accepts_length_and_count_expansions() { r54_mk; r54_add content/day00.md $'```sh\necho ${#x}\necho $#\necho "$#" ${#arr[@]}\n```'; r54_expect_pass; }
test_r54_accepts_url_fragment_and_percent_23() { r54_mk; r54_add content/day00.md $'```sh\ncurl -I https://example.com/page#section\nopen https://example.com/a%23b\n```'; r54_expect_pass; }
test_r54_accepts_hash_inside_quotes() {
  r54_mk
  r54_add content/day00.md $'```sh\necho "#fff"\necho \'#000000\'\necho "a # b"\necho \'it # works\'\ncolor="#ff0000"\n```'
  r54_expect_pass
}
test_r54_accepts_escaped_hash_and_mid_word_hash() { r54_mk; r54_add content/day00.md $'```sh\necho \\# literal\necho foo#bar\necho a#b#c\n```'; r54_expect_pass; }
test_r54_accepts_hash_in_heredoc_body() { r54_mk; r54_add content/day00.md $'```sh\ncat > f.tfvars <<EOF\n# comment inside the file being written\nx = 1 # note\nEOF\ncat <<-\'END\'\n\t# also data\n\tEND\n```'; r54_expect_pass; }
test_r54_accepts_hash_in_multiline_quoted_string() { r54_mk; r54_add content/day00.md $'```sh\necho "first line\n# second line is still inside the quote\nthird"\n```'; r54_expect_pass; }
test_r54_accepts_here_string_and_arithmetic_hash() { r54_mk; r54_add content/day00.md $'```sh\ngrep x <<< "a # b"\necho $((16#ff))\n```'; r54_expect_pass; }
test_r54_accepts_comment_text_after_fence_closes() { r54_mk; r54_add content/day00.md $'```sh\nls\n```\n# back in prose, not a comment in code'; r54_expect_pass; }
test_r54_state_resets_between_fences() { r54_mk; r54_add content/day00.md $'```sh\necho \'open quote never closed\n```\n\n```sh\nls\n```'; r54_expect_pass; }
test_r54_scanner_accepts_output_label_variants() { r54_scan $'```text\n# x\n```\n```json\n# x\n```\n```hcl\n# x\n```'; assert_status "$rc" 0 "$out"; }

# ---- fail-closed: a missing or broken scanner must not pass ----
test_r54_missing_scanner_fails_the_day() { r54_mk; R54_SCAN=$SB/none; DAY_SH_COPY=$SB/day_copy; mkdir -p "$DAY_SH_COPY"; cp "$TESTS_DIR/day.sh" "$TESTS_DIR/tryscan.sh" "$DAY_SH_COPY/"; DAY_SH=$DAY_SH_COPY/day.sh; r54_run; assert_nonzero "$rc"; assert_contains "$out" "r54:"; }

# ---- whole-track list on Day 0: checkpoints, capstone and every other lab markdown file ----
test_r54_comment_in_checkpoint_file_fails() { r54_mk; mkdir -p "$OP_DIR/content"; printf '```sh\nls # x\n```\n' > "$OP_DIR/content/checkpoint1.md"; r54_expect_fail; }
test_r54_comment_in_capstone_content_fails() { r54_mk; printf '```sh\nls # x\n```\n' > "$OP_DIR/content/capstone.md"; r54_expect_fail; }
test_r54_comment_in_capstone_lab_readme_fails() { r54_mk; mkdir -p "$OP_DIR/labs/capstone"; printf '```zsh\n# x\n```\n' > "$OP_DIR/labs/capstone/README.md"; r54_expect_fail; }
test_r54_comment_in_faults_solution_fails() { r54_mk; mkdir -p "$OP_DIR/labs/faults"; printf '```sh\nls # x\n```\n' > "$OP_DIR/labs/faults/SOLUTION.md"; r54_expect_fail; }
test_r54_comment_in_checkpoint_key_fails() { r54_mk; mkdir -p "$OP_DIR/labs/day06"; printf '```\nls # x\n```\n' > "$OP_DIR/labs/day06/CHECKPOINT1-KEY.md"; r54_expect_fail; }
test_r54_whole_track_list_skips_tests_out_and_learner_work() {
  r54_mk; local d
  for d in tests out capstone/work; do mkdir -p "$OP_DIR/labs/$d"; printf '```sh\nls # x\n```\n' > "$OP_DIR/labs/$d/NOTES.md"; done
  r54_expect_pass
}

# ---- fixes of round 1 ----
test_r54_broken_awk_fails_closed() { printf '```sh\nls # x\n```\n' > "$SB/s.md"; printf '#!/bin/bash\nexit 2\n' > "$SB/bin/awk"; chmod +x "$SB/bin/awk"; out=$(PATH="$SB/bin:$PATH" /bin/bash "$R54_SCAN" "$SB/s.md" 2>&1) && rc=0 || rc=$?; assert_nonzero "$rc"; assert_not_contains "$out" "R54-OK"; }
test_r54_rejects_comment_after_closing_paren_and_backtick() { r54_scan $'```sh\n(ls)# x\n```'; assert_nonzero "$rc"; r54_scan $'```sh\necho `ls`# x\n```'; assert_nonzero "$rc"; }
test_r54_label_case_is_ignored() { r54_scan $'```SH\nls # x\n```'; assert_nonzero "$rc"; r54_scan $'```Bash\nls # x\n```'; assert_nonzero "$rc"; }
test_r54_arithmetic_shift_is_not_a_heredoc() { r54_scan $'```sh\necho $((1<<2))\nls # x\n```'; assert_nonzero "$rc"; }
test_r54_heredoc_word_with_hyphen_and_indented_terminator() { r54_scan $'```sh\ncat <<END-X\n# data\nEND-X\nls\n```'; assert_status "$rc" 0 "$out"; r54_scan $'  ```sh\n  cat <<EOF\n  # data\n  EOF\n  ls\n  ```'; assert_status "$rc" 0 "$out"; }
