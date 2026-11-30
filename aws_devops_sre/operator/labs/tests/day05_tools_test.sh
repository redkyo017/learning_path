# Tests for labs/day05/waf-probe.sh. Sourced by run.sh; sandbox with stub aws, terraform and curl, real jq.
W5=$LABS_DIR/day05/waf-probe.sh

w5_setup() { # w5_setup [KEY=VALUE for lab.env...]
  write_env ENABLE_ACCOUNT_B=false DOMAIN_NAME= "$@"
  mkdir -p "$SB/layers/edge" "$SB/resp"
  export LAYERS_DIR="$SB/layers" STUB_RESP="$SB/resp"
  export STUB_TF_JSON='{"web_acl_id":{"value":"11111111-aaaa"},"web_acl_name":{"value":"opslab-edge"},"web_acl_arn":{"value":"arn:aws:wafv2:us-east-1:444444444444:global/webacl/opslab-edge/11111111-aaaa"},"distribution_id":{"value":"E1STUB"},"distribution_domain":{"value":"d1stub.cloudfront.net"}}'
  cat > "$SB/bin/curl" <<'EOS'
#!/bin/bash
# Stub curl. Like the real one it treats every non-option word as a URL, so a stray word (for example GET) is a second URL.
echo "curl $*" >> "${STUB_LOG:-/dev/null}.curl"
all="$*"; urls=0; bad=
while [ $# -gt 0 ]; do
  case "$1" in
    -o|-w|-H|-X|--max-time|--data-binary) shift ;;
    -*) ;;
    *) urls=$((urls+1)); case "$1" in https://*) ;; *) bad="$1" ;; esac ;;
  esac
  shift
done
if [ -n "$bad" ]; then echo "curl: (3) URL rejected: $bad" >&2; echo "stray non-URL word: $bad" >> "${STUB_LOG:-/dev/null}.curlbad"; fi
if [ "$urls" -ne 1 ]; then echo "stub curl: expected exactly one URL, got $urls" >> "${STUB_LOG:-/dev/null}.curlbad"; fi
case "$all" in *'@-'*) wc -c | tr -d ' ' >> "${STUB_LOG:-/dev/null}.curlbody" ;; esac
case "$all" in *%{http_code}*) printf '%s' "${STUB_CURL_CODE:-200}" ;; esac
[ -z "$bad" ] || exit 3
exit "${STUB_CURL_RC:-0}"
EOS
  chmod +x "$SB/bin/curl"
}
w5() { out=$(/bin/bash "$W5" "$@" 2>&1) && rc=0 || rc=$?; }

ARN='arn:aws:wafv2:us-east-1:444444444444:global/webacl/opslab-edge/11111111-aaaa'
w5_acl_json() { printf '%s' '{"WebACL":{"Name":"opslab-edge","Capacity":800,"DefaultAction":{"Allow":{}},"Rules":[{"Name":"core-rule-set","Priority":30,"OverrideAction":{"None":{}},"Statement":{"ManagedRuleGroupStatement":{"VendorName":"AWS","Name":"AWSManagedRulesCommonRuleSet","RuleActionOverrides":[{"Name":"SizeRestrictions_BODY","ActionToUse":{"Count":{}}}]}}},{"Name":"rate-per-ip","Priority":10,"Action":{"Count":{}},"Statement":{"RateBasedStatement":{"Limit":100}}}]}}'; }

# ---- status ----
test_status_lists_rules_in_priority_order_and_attachment() {
  w5_setup; w5_acl_json > "$SB/resp/any.any.wafv2.get-web-acl"
  printf '%s' "$ARN" > "$SB/resp/any.any.cloudfront.get-distribution"
  printf 'arn:aws:logs:us-east-1:444444444444:log-group:aws-waf-logs-opslab-edge' > "$SB/resp/any.any.wafv2.get-logging-configuration"
  w5 status; assert_status "$rc" 0 "$out"
  assert_contains "$out" "10  rate-per-ip  action=Count"; assert_contains "$out" "30  core-rule-set  action=  group_override=None  per-rule count overrides=1"
  assert_contains "$out" "attached: the distribution E1STUB"; assert_contains "$out" "aws-waf-logs-opslab-edge"
  assert_no_mutating
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|us-east-1|wafv2 get-web-acl"
}
test_status_not_attached_fails() {
  w5_setup; w5_acl_json > "$SB/resp/any.any.wafv2.get-web-acl"; : > "$SB/resp/any.any.cloudfront.get-distribution"
  printf 'x' > "$SB/resp/any.any.wafv2.get-logging-configuration"
  w5 status; assert_nonzero "$rc"; assert_contains "$out" "NOT ATTACHED"
}
test_status_other_id_on_distribution_is_not_a_pass() {
  w5_setup; w5_acl_json > "$SB/resp/any.any.wafv2.get-web-acl"; printf 'arn:something-else' > "$SB/resp/any.any.cloudfront.get-distribution"
  printf 'x' > "$SB/resp/any.any.wafv2.get-logging-configuration"
  w5 status; assert_nonzero "$rc"; assert_contains "$out" "check before you trust it"
}
test_status_null_web_acl_dies_without_aws_reads() {
  w5_setup; export STUB_TF_JSON='{}'; w5 status; assert_nonzero "$rc"; assert_contains "$out" "is null"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "wafv2"
}
test_status_logging_read_failure_fails() {
  w5_setup; w5_acl_json > "$SB/resp/any.any.wafv2.get-web-acl"; printf '%s' "$ARN" > "$SB/resp/any.any.cloudfront.get-distribution"
  echo 'ERR:WAFNonexistentItemException' > "$SB/resp/any.any.wafv2.get-logging-configuration"
  w5 status; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT READ the logging configuration"
}
test_account_failure_reads_nothing() {
  w5_setup; export STUB_ACCOUNT=999999999999; w5 status; assert_nonzero "$rc"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "wafv2"; assert_not_contains "$(cat "$STUB_LOG.sv")" "logs"
}

# ---- logs ----
w5_events() { # a block record and a counted record, as get-log-events returns them
  local m1 m2
  m1=$(jq -c -n '{action:"BLOCK",terminatingRuleId:"core-rule-set",httpRequest:{clientIp:"198.51.100.4",httpMethod:"POST",uri:"/nocache"},ruleGroupList:[{terminatingRule:{ruleId:"SizeRestrictions_BODY"}}],labels:[{name:"awswaf:managed:aws:core-rule-set:SizeRestrictions_Body"}]}')
  m2=$(jq -c -n '{action:"ALLOW",terminatingRuleId:"Default_Action",httpRequest:{clientIp:"198.51.100.4",httpMethod:"POST",uri:"/echo"},nonTerminatingMatchingRules:[{ruleId:"rate-per-ip",action:"COUNT"}],ruleGroupList:[{nonTerminatingMatchingRules:[{ruleId:"SizeRestrictions_BODY",action:"COUNT"}]}],labels:[{name:"awswaf:managed:aws:core-rule-set:SizeRestrictions_Body"}]}')
  jq -n --arg a "$m1" --arg b "$m2" '[{timestamp:1764400000000,message:$a},{timestamp:1764400060000,message:$b}]'
}
test_logs_one_line_per_record_with_rule_and_label() {
  w5_setup; printf 'us-east-1_opslab-edge_0' > "$SB/resp/any.any.logs.describe-log-streams"; w5_events > "$SB/resp/any.any.logs.get-log-events"
  w5 logs 5; assert_status "$rc" 0 "$out"
  assert_contains "$out" "BLOCK  198.51.100.4  POST /nocache  terminating=core-rule-set  group-rule=SizeRestrictions_BODY"
  assert_contains "$out" "ALLOW  198.51.100.4  POST /echo"; assert_contains "$out" "counted=rate-per-ip,SizeRestrictions_BODY"
  assert_contains "$out" "labels=awswaf:managed:aws:core-rule-set:SizeRestrictions_Body"
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|us-east-1|logs get-log-events"; assert_no_mutating
}
test_logs_without_a_stream_is_not_a_pass() { w5_setup; : > "$SB/resp/any.any.logs.describe-log-streams"; w5 logs; assert_nonzero "$rc"; assert_contains "$out" "no log stream yet"; }
test_logs_group_missing_fails() { w5_setup; echo 'ERR:ResourceNotFoundException' > "$SB/resp/any.any.logs.describe-log-streams"; w5 logs; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT READ log group"; }
test_logs_bad_count_rejected() { w5_setup; w5 logs abc; assert_nonzero "$rc"; w5 logs 0; assert_nonzero "$rc"; w5 logs 101; assert_nonzero "$rc"; }
test_logs_raw_prints_whole_record() {
  w5_setup; printf 'us-east-1_opslab-edge_0' > "$SB/resp/any.any.logs.describe-log-streams"; w5_events > "$SB/resp/any.any.logs.get-log-events"
  w5 logs raw; assert_status "$rc" 0 "$out"; assert_contains "$out" '"ruleGroupList"'; assert_contains "$out" '"uri": "/echo"'
}
test_logs_unparsable_message_does_not_crash() {
  w5_setup; printf 'us-east-1_opslab-edge_0' > "$SB/resp/any.any.logs.describe-log-streams"
  echo '[{"timestamp":1764400000000,"message":"not json"}]' > "$SB/resp/any.any.logs.get-log-events"
  w5 logs; assert_status "$rc" 0 "$out"
}

# ---- names ----
w5_names_setup() {
  w5_setup
  cat > "$SB/layers/edge/waf.tf" <<'EOT'
locals {
  crs_rules = [
    "A_ONE", "B_TWO",
    "C_THREE",
  ]
  kbi_rules = [
    "K_ONE",
  ]
  crs_count = var.waf_mode == "count" ? local.crs_rules : []
}
EOT
  mv "$SB/bin/aws" "$SB/bin/aws.orig"
  cat > "$SB/bin/aws" <<'EOS'
#!/bin/bash
case "$*" in
  *describe-managed-rule-group*)
    "$(dirname "$0")/aws.orig" "$@" > /dev/null 2>&1
    n=; prev=; for a in "$@"; do [ "$prev" = --name ] && n=$a; prev=$a; done
    if [ -f "$STUB_RESP/rg.$n" ]; then cat "$STUB_RESP/rg.$n"; exit 0; fi
    echo "no canned answer" >&2; exit 254 ;;
esac
exec "$(dirname "$0")/aws.orig" "$@"
EOS
  chmod +x "$SB/bin/aws"
  printf 'A_ONE\tB_TWO\tC_THREE' > "$SB/resp/rg.AWSManagedRulesCommonRuleSet"
  printf 'K_ONE' > "$SB/resp/rg.AWSManagedRulesKnownBadInputsRuleSet"
}
test_names_identical_passes() {
  w5_names_setup; w5 names; assert_status "$rc" 0 "$out"
  assert_contains "$out" "AWSManagedRulesCommonRuleSet: 3 names in waf.tf, 3 listed by AWS"; assert_contains "$out" "identical"; assert_no_mutating
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|us-east-1|wafv2 describe-managed-rule-group"
}
test_names_unknown_to_aws_fails() {
  w5_names_setup; printf 'A_ONE\tC_THREE' > "$SB/resp/rg.AWSManagedRulesCommonRuleSet"
  w5 names; assert_status "$rc" 1 "$out"; assert_contains "$out" "IN waf.tf BUT NOT IN AWS"; assert_contains "$out" "    B_TWO"; assert_contains "$out" "silently ignores"
}
test_names_new_in_aws_fails() {
  w5_names_setup; printf 'A_ONE\tB_TWO\tC_THREE\tD_NEW' > "$SB/resp/rg.AWSManagedRulesCommonRuleSet"
  w5 names; assert_status "$rc" 1 "$out"; assert_contains "$out" "IN AWS BUT NOT IN waf.tf"; assert_contains "$out" "    D_NEW"; assert_contains "$out" "enforces even in count mode"
}
test_names_case_difference_is_a_mismatch() {
  w5_names_setup; printf 'A_ONE\tB_Two\tC_THREE' > "$SB/resp/rg.AWSManagedRulesCommonRuleSet"
  w5 names; assert_status "$rc" 1 "$out"; assert_contains "$out" "    B_TWO"; assert_contains "$out" "    B_Two"
}
test_names_empty_answer_is_not_a_pass() { w5_names_setup; : > "$SB/resp/rg.AWSManagedRulesKnownBadInputsRuleSet"; w5 names; assert_nonzero "$rc"; assert_contains "$out" "cannot compare"; }
test_names_api_failure_is_not_a_pass() { w5_names_setup; rm -f "$SB/resp/rg.AWSManagedRulesKnownBadInputsRuleSet"; w5 names; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT READ rule group"; }
test_names_parses_the_real_waf_tf() {
  w5_names_setup; cp "$LABS_DIR/layers/edge/waf.tf" "$SB/layers/edge/waf.tf"   # tracked file; update these counts when the lists change
  w5 names; assert_status "$rc" 1 "$out"
  assert_contains "$out" "== AWSManagedRulesCommonRuleSet: 22 names in waf.tf"; assert_contains "$out" "== AWSManagedRulesKnownBadInputsRuleSet: 20 names in waf.tf"
}

# ---- send ----
test_send_ok_requests_healthz() { w5_setup; w5 send ok; assert_status "$rc" 0 "$out"; assert_contains "$out" "-> 200"; assert_contains "$(cat "$STUB_LOG.curl")" "https://d1stub.cloudfront.net/healthz"; assert_not_contains "$(cat "$STUB_LOG")" "wafv2"; }
test_send_xss_and_log4j_encode_the_payload() {
  w5_setup; export STUB_CURL_CODE=403
  w5 send xss; assert_status "$rc" 0 "$out"; assert_contains "$out" "-> 403"; assert_contains "$(cat "$STUB_LOG.curl")" "%3Cscript%3E"
  w5 send log4j; assert_contains "$(cat "$STUB_LOG.curl")" "%24%7Bjndi%3Aldap"
}
test_send_nouseragent_removes_the_header() { w5_setup; w5 send nouseragent; assert_status "$rc" 0 "$out"; assert_contains "$(cat "$STUB_LOG.curl")" "-H User-Agent: "; }
test_send_body_sends_the_requested_size() {
  w5_setup; w5 send body /echo 12; assert_status "$rc" 0 "$out"
  assert_contains "$out" "POST /echo with a 12 KB body"; assert_eq "$(cat "$STUB_LOG.curlbody")" 12288
  assert_contains "$(cat "$STUB_LOG.curl")" "https://d1stub.cloudfront.net/echo"
}
test_send_body_rejects_bad_input() {
  w5_setup
  w5 send body /echo 16; assert_nonzero "$rc"; w5 send body /echo 0; assert_nonzero "$rc"; w5 send body echo 5; assert_nonzero "$rc"; w5 send body; assert_nonzero "$rc"; w5 send body /echo x; assert_nonzero "$rc"
  [ ! -s "$STUB_LOG.curl" ] || fail "curl ran for rejected input"
}
test_send_flood_counts_status_codes() { w5_setup; w5 send flood 5; assert_status "$rc" 0 "$out"; assert_contains "$out" "5 200"; assert_eq "$(wc -l < "$STUB_LOG.curl" | tr -d ' ')" 5; }
test_send_flood_bounds_and_curl_failure() {
  w5_setup; w5 send flood 0; assert_nonzero "$rc"; w5 send flood 401; assert_nonzero "$rc"; w5 send flood x; assert_nonzero "$rc"
  export STUB_CURL_RC=7; w5 send flood 3; assert_nonzero "$rc"; assert_contains "$out" "curl failed"
}
test_send_unknown_case_and_usage() { w5_setup; w5 send bogus; assert_nonzero "$rc"; w5 send; assert_status "$rc" 2; w5; assert_status "$rc" 2; w5 bogus; assert_status "$rc" 2; w5 status extra; assert_status "$rc" 2; }

# ---- review round 1 ----
w5_nostray() { [ ! -e "$STUB_LOG.curlbad" ] || fail "curl got a stray argument: $(cat "$STUB_LOG.curlbad")"; }
test_send_never_gives_curl_a_stray_word() {
  w5_setup
  w5 send ok; assert_status "$rc" 0 "$out"; w5 send xss; w5 send log4j; w5 send nouseragent; w5 send body /echo 3; w5 send flood 2
  w5_nostray; assert_not_contains "$out" "000"
  assert_eq "$(wc -l < "$STUB_LOG.curl" | tr -d ' ')" 7
}
test_send_stub_rejects_a_stray_word() {   # the stub itself must catch what the old helper did: a method word passed as a URL
  w5_setup; out=$(curl -s -o /dev/null -w '%{http_code}' GET https://d1stub.cloudfront.net/healthz 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "URL rejected"
}
test_send_curl_failure_is_not_a_pass() {
  w5_setup; export STUB_CURL_RC=7
  for c in ok xss log4j nouseragent; do w5 send $c; assert_nonzero "$rc" "$c"; assert_contains "$out" "curl failed"; assert_not_contains "$out" "->"; done
  w5 send body /echo 5; assert_nonzero "$rc"; assert_contains "$out" "curl failed"; assert_not_contains "$out" "->"
}
test_send_flood_defaults_to_400_and_explains_the_lag() {
  w5_setup; w5 send flood; assert_status "$rc" 0 "$out"; assert_contains "$out" "sent 400 GET"; assert_contains "$out" "400 200"; assert_contains "$out" "usually under 30 s"
  assert_eq "$(wc -l < "$STUB_LOG.curl" | tr -d ' ')" 400
}
test_send_body_path_is_restricted() { w5_setup; w5 send body '/echo?x=1' 5; assert_nonzero "$rc"; w5 send body '/a b' 5; assert_nonzero "$rc"; [ ! -s "$STUB_LOG.curl" ] || fail "curl ran"; }
test_send_extra_arguments_rejected() { w5_setup; w5 send ok extra; assert_nonzero "$rc"; w5 send flood 3 4; assert_nonzero "$rc"; w5 logs 3 4; assert_status "$rc" 2; }
test_logs_four_streams_with_a_none_line() {
  w5_setup; printf 'us-east-1_opslab-edge_0\tus-east-1_opslab-edge_1\tus-east-1_opslab-edge_2\nNone\n' > "$SB/resp/any.any.logs.describe-log-streams"; w5_events > "$SB/resp/any.any.logs.get-log-events"
  w5 logs 5; assert_status "$rc" 0 "$out"; assert_contains "$out" "BLOCK  198.51.100.4"
  assert_eq "$(/usr/bin/grep -c 'logs get-log-events' "$STUB_LOG")" 3
  assert_not_contains "$(cat "$STUB_LOG")" "log-stream-name None"
  assert_not_contains "$(cat "$STUB_LOG")" "--max-items"; assert_contains "$(cat "$STUB_LOG")" "logStreams[:3]"
}
test_logs_only_a_none_line_is_no_stream() { w5_setup; printf 'None\n' > "$SB/resp/any.any.logs.describe-log-streams"; w5 logs; assert_nonzero "$rc"; assert_contains "$out" "no log stream yet"; }
# run.sh's allow-list: the three reads are reads; credential reads stay refused
test_run_allowlist_reads_and_refusals() {
  is_mutating_call 'logs get-log-events' && fail "logs get-log-events must be a read"
  is_mutating_call 'wafv2 get-logging-configuration' && fail "wafv2 get-logging-configuration must be a read"
  is_mutating_call 'cloudfront get-vpc-origin' && fail "cloudfront get-vpc-origin must be a read"
  is_mutating_call 'secretsmanager get-secret-value' || fail "secretsmanager get-secret-value must stay mutating"
  is_mutating_call 'sts get-session-token' || fail "sts get-session-token must stay mutating"
  is_mutating_call 'ssm get-parameter' || fail "ssm get-parameter must stay mutating"
  is_mutating_call 'logs start-query' || fail "logs start-query must stay mutating"
}
test_run_assert_no_mutating_refuses_a_secret_read() {
  w5_setup; echo "secretsmanager get-secret-value" >> "$STUB_LOG.sv"
  out=$( ( assert_no_mutating ) 2>&1 ) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "mutating call logged"
}
