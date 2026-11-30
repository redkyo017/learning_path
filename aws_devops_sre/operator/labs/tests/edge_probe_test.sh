# Tests for day04/edge-probe.sh (Day 4 read-only helper): stub aws, curl, dig, terraform; real jq. Sourced by run.sh.
EP=$LABS_DIR/day04/edge-probe.sh

ep_setup() { # ep_setup [KEY=VALUE for lab.env...]  fake edge/service outputs and tailored curl/dig stubs
  write_env "$@"
  mkdir -p "$SB/layers/edge" "$SB/layers/service" "$SB/resp"
  export LAYERS_DIR="$SB/layers" STUB_RESP="$SB/resp" EDGE_PROBE_SLEEP=0
  export STUB_TF_JSON='{"distribution_id":{"value":"E1STUB"},"distribution_domain":{"value":"d1stub.cloudfront.net"},"alb_dns_name":{"value":"alb-stub.elb.example"}}'
  cat > "$SB/bin/curl" <<'EOS'
#!/bin/bash
echo "curl $*" >> "${STUB_LOG:-/dev/null}.curl"
if [ -n "${STUB_CURL_OUT:-}" ]; then printf '%b' "$STUB_CURL_OUT"; fi
case "$*" in *%{http_code}*) printf '%s %s' "${STUB_CURL_CODE:-000}" "${STUB_CURL_TC:-0.000000}" ;; esac
exit "${STUB_CURL_RC:-0}"
EOS
  cat > "$SB/bin/dig" <<'EOS'
#!/bin/bash
echo "dig $*" >> "${STUB_LOG:-/dev/null}.dig"
[ "${STUB_DIG_FAIL:-}" = 1 ] && { echo ";; connection timed out" >&2; exit 9; }
type=; name=; cd=0; short=0; comments=0; answer=0
for a in "$@"; do
  case "$a" in NS|CNAME|TXT) type=$a ;; +cd) cd=1 ;; +short) short=1 ;; +comments) comments=1 ;; +answer) answer=1 ;; +*|@*) ;; *) name=$a ;; esac
done
case " $* " in *" @8.8.8.8 "*) [ "${STUB_DIG_FAIL_RESOLVER:-}" != 1 ] || { echo ";; connection timed out; no servers could be reached" >&2; exit 9; } ;; esac
[ "${STUB_DIG_FAIL_TYPE:-}" = "$type" ] && { echo ";; connection timed out" >&2; exit 9; }
case "$name" in *.example.net.example.net|*.example.net.example.net.) [ "${STUB_DIG_FAIL_APPENDED:-}" != 1 ] || { echo ";; connection timed out" >&2; exit 9; } ;; esac
# like real dig: a TXT query at a name that holds a CNAME also prints the CNAME record (its target in +short mode)
if [ "$type" = TXT ] && [ "${STUB_DIG_EMPTY:-}" != 1 ]; then
  case "$name" in _*)
    if [ $answer = 1 ]; then echo "$name 60 IN CNAME ${STUB_DIG_CNAME:-_val.acm-validations.aws.}"; [ -z "${STUB_DIG_TXT_AT_TARGET:-}" ] || echo "${STUB_DIG_CNAME:-_val.acm-validations.aws.} 60 IN TXT \"$STUB_DIG_TXT_AT_TARGET\""; [ -z "${STUB_DIG_TXT:-}" ] || echo "${STUB_DIG_TXT_OWNER:-$name} 60 IN TXT \"$STUB_DIG_TXT\""; exit 0
    else echo "${STUB_DIG_CNAME:-_val.acm-validations.aws.}"; [ -z "${STUB_DIG_TXT:-}" ] || echo "\"$STUB_DIG_TXT\""; exit 0; fi ;;
  esac
fi
if [ $comments = 1 ]; then
  if [ $cd = 1 ]; then s=${STUB_DIG_STATUS_CD:-NOERROR}; else s=${STUB_DIG_STATUS:-NOERROR}; fi
  echo ";; ->>HEADER<<- opcode: QUERY, status: $s, id: 1"; exit 0
fi
case "$type" in
  NS) printf '%s\n' ${STUB_DIG_NS:-ns-1.example.org. ns-2.example.org.} ;;
  TXT) [ -z "${STUB_DIG_TXT:-}" ] || echo "\"$STUB_DIG_TXT\"" ;;
  CNAME)
    case "$name" in
      *.example.net.example.net|*.example.net.example.net.) [ "${STUB_DIG_APPENDED:-}" != 1 ] || echo "${STUB_DIG_APPENDED_VALUE:-_val.acm-validations.aws.}" ;;
      _*) [ "${STUB_DIG_EMPTY:-}" = 1 ] || echo "${STUB_DIG_CNAME:-_val.acm-validations.aws.}" ;;
    esac ;;
esac
exit 0
EOS
  chmod +x "$SB/bin/curl" "$SB/bin/dig"
  printf '/hostedzone/Z1\texample.net.\tFalse' > "$SB/resp/any.any.route53.list-hosted-zones"
  printf 'ns-1.example.org.\tns-2.example.org.' > "$SB/resp/any.any.route53.list-resource-record-sets"
  printf 'arn:use1stub' > "$SB/resp/any.us-east-1.acm.list-certificates"
  printf 'arn:regstub' > "$SB/resp/any.ap-southeast-1.acm.list-certificates"
  printf '{"Certificate":{"DomainName":"lab.example.net","Status":"PENDING_VALIDATION","DomainValidationOptions":[{"ResourceRecord":{"Name":"_abc.lab.example.net.","Value":"_val.acm-validations.aws."}}]}}' > "$SB/resp/any.us-east-1.acm.describe-certificate"
  printf '{"Certificate":{"DomainName":"origin.lab.example.net","Status":"ISSUED","DomainValidationOptions":[{"ResourceRecord":{"Name":"_def.origin.lab.example.net.","Value":"_val.acm-validations.aws."}}]}}' > "$SB/resp/any.ap-southeast-1.acm.describe-certificate"
}
ep() { out=$(/bin/bash "$EP" "$@" 2>&1) && rc=0 || rc=$?; }

# ---- headers ----
test_headers_success_exits_zero() {
  ep_setup; export STUB_CURL_OUT='HTTP/2 200\r\nx-cache: Hit from cloudfront\r\nage: 5\r\ncache-control: public, max-age=60\r\n\r\n{"time":"t"}\n'
  ep headers /cache/7 2; assert_status "$rc" 0 "$out"
  assert_contains "$out" "Hit from cloudfront"; assert_contains "$out" "--- request 2"
}
test_headers_one_request_exits_zero() { ep_setup; export STUB_CURL_OUT='HTTP/2 200\r\n\r\n{}\n'; ep headers /x 1; assert_status "$rc" 0 "$out"; }
test_headers_zero_rejected() { ep_setup; ep headers /x 0; assert_nonzero "$rc"; assert_contains "$out" "1 or more"; }
test_headers_non_number_rejected() { ep_setup; ep headers /x abc; assert_nonzero "$rc"; }
test_headers_not_http_fails() { ep_setup; export STUB_CURL_OUT='<html>nothing useful</html>\n'; ep headers /x 1; assert_nonzero "$rc"; assert_contains "$out" "not an HTTP response"; }
test_headers_curl_failure_fails() { ep_setup; export STUB_CURL_RC=7; ep headers /x 1; assert_nonzero "$rc"; assert_contains "$out" "curl failed"; }

# ---- echo ----
test_echo_empty_body_fails() { ep_setup; export STUB_CURL_OUT=''; ep echo; assert_nonzero "$rc"; assert_contains "$out" "empty answer"; }
test_echo_shows_host_and_xff() {
  ep_setup; export STUB_CURL_OUT='{"client_ip":"198.51.100.4","remote_addr":"10.0.0.1:1","host":"origin.lab.example.net","headers":{"X-Forwarded-For":["198.51.100.4, 203.0.113.9"]}}'
  ep echo; assert_status "$rc" 0 "$out"; assert_contains "$out" "origin.lab.example.net"; assert_contains "$out" "198.51.100.4, 203.0.113.9"
  ep echo 192.0.2.99; assert_contains "$(cat "$STUB_LOG.curl")" "X-Forwarded-For: 192.0.2.99"
}
test_echo_ipv6_note() {
  ep_setup; export STUB_CURL_OUT='{"client_ip":"x","remote_addr":"r","host":"h","headers":{"X-Forwarded-For":["2001:db8::1, 203.0.113.9"]}}'
  ep echo; assert_status "$rc" 0 "$out"; assert_contains "$out" "IPv6"
}
test_echo_not_json_fails() { ep_setup; export STUB_CURL_OUT='Bad Gateway'; ep echo; assert_nonzero "$rc"; }

# ---- direct ----
test_direct_timeout_is_ok_no_domain_uses_port_80() {
  ep_setup DOMAIN_NAME=; export STUB_CURL_RC=28 STUB_CURL_CODE=000
  ep direct; assert_status "$rc" 0 "$out"; assert_contains "$out" "curl exit 28"; assert_contains "$out" "OK: no connection"
  assert_contains "$(cat "$STUB_LOG.curl")" "http://alb-stub.elb.example/healthz"; assert_not_contains "$(cat "$STUB_LOG.curl")" " -k "
}
test_direct_with_domain_probes_443() {
  ep_setup; export STUB_CURL_RC=28 STUB_CURL_CODE=000
  ep direct; assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_LOG.curl")" "https://alb-stub.elb.example/healthz"; assert_contains "$(cat "$STUB_LOG.curl")" " -k "
}
test_direct_dns_failure_is_not_a_pass() { ep_setup DOMAIN_NAME=; export STUB_CURL_RC=6 STUB_CURL_CODE=000; ep direct; assert_status "$rc" 2 "$out"; assert_contains "$out" "COULD NOT TELL"; }
test_direct_answer_fails() { ep_setup DOMAIN_NAME=; export STUB_CURL_RC=0 STUB_CURL_CODE=200; ep direct; assert_status "$rc" 1 "$out"; assert_contains "$out" "REACHABLE"; }
test_direct_refused_is_not_a_drop() { ep_setup DOMAIN_NAME=; export STUB_CURL_RC=7 STUB_CURL_CODE=000; ep direct; assert_status "$rc" 1 "$out"; assert_contains "$out" "REFUSED"; }

# ---- dns ----
test_dns_healthy_checks_both_certificates() {
  ep_setup; ep dns; assert_status "$rc" 0 "$out"
  assert_contains "$out" "public zone example.net"; assert_contains "$out" "delegation OK"
  assert_contains "$out" "== ACM use1"; assert_contains "$out" "== ACM regional"
  assert_contains "$out" "_abc.lab.example.net."; assert_contains "$out" "_def.origin.lab.example.net."
  assert_contains "$out" "CNAME: OK"; assert_contains "$out" "TXT at the same name: none"
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|ap-southeast-1|acm describe-certificate"
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|us-east-1|acm describe-certificate"
  assert_no_mutating
}
test_dns_subdomain_uses_parent_zone_for_ns() {
  ep_setup; ep dns; assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_LOG.dig")" "NS example.net"; assert_not_contains "$(cat "$STUB_LOG.dig")" "NS lab.example.net"
}
test_dns_missing_cname_fails() { ep_setup; export STUB_DIG_EMPTY=1; ep dns; assert_nonzero "$rc"; assert_contains "$out" "CNAME: EMPTY"; }
test_dns_wrong_value_fails() { ep_setup; export STUB_DIG_CNAME=_other.example.org.; ep dns; assert_nonzero "$rc"; assert_contains "$out" "CNAME: DIFFERENT"; }
test_dns_txt_clash_fails() { ep_setup; export STUB_DIG_TXT=v=spf1; ep dns; assert_nonzero "$rc"; assert_contains "$out" "TXT at the same name: yes"; }
test_dns_appended_domain_fails() { ep_setup; export STUB_DIG_APPENDED=1; ep dns; assert_nonzero "$rc"; assert_contains "$out" "APPENDED"; }
test_dns_dnssec_servfail_fails() { ep_setup; export STUB_DIG_STATUS=SERVFAIL STUB_DIG_STATUS_CD=NOERROR; ep dns; assert_nonzero "$rc"; assert_contains "$out" "DNSSEC validation is failing"; }
test_dns_delegation_mismatch_fails() { ep_setup; export STUB_DIG_NS=ns-9.other.org.; ep dns; assert_nonzero "$rc"; assert_contains "$out" "DELEGATION MISMATCH"; }
test_dns_private_zone_fails() {
  ep_setup; printf '/hostedzone/Z9\texample.net.\tTrue' > "$SB/resp/any.any.route53.list-hosted-zones"
  ep dns; assert_nonzero "$rc"; assert_contains "$out" "PRIVATE zone"
}
test_dns_public_zone_wins_over_private_of_same_name() {
  ep_setup; printf '/hostedzone/Z9\texample.net.\tTrue\n/hostedzone/Z1\texample.net.\tFalse' > "$SB/resp/any.any.route53.list-hosted-zones"
  ep dns; assert_status "$rc" 0 "$out"; assert_contains "$out" "(Z1)"
}
test_dns_no_zone_fails() { ep_setup; printf '/hostedzone/Z1\tunrelated.org.\tFalse' > "$SB/resp/any.any.route53.list-hosted-zones"; ep dns; assert_nonzero "$rc"; assert_contains "$out" "no hosted zone"; }
test_dns_dig_failure_is_not_a_pass() { ep_setup; export STUB_DIG_FAIL=1; ep dns; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT RUN dig"; }
test_dns_cert_list_none_is_handled() { ep_setup; printf 'None' > "$SB/resp/any.us-east-1.acm.list-certificates"; ep dns; assert_status "$rc" 0 "$out"; assert_contains "$out" "(none)"; }
test_dns_needs_a_domain() { ep_setup DOMAIN_NAME=; ep dns; assert_nonzero "$rc"; assert_contains "$out" "DOMAIN_NAME is empty"; }
test_dns_account_failure_reads_nothing() {
  ep_setup; export STUB_ACCOUNT=999999999999; ep dns; assert_nonzero "$rc"; assert_contains "$out" "999999999999"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "route53"; assert_not_contains "$(cat "$STUB_LOG.sv")" "acm"
}


# ---- review round 2 ----
test_dns_healthy_cname_is_not_a_txt_clash() {
  ep_setup; ep dns; assert_status "$rc" 0 "$out"; assert_not_contains "$out" "TXT at the same name: yes"; assert_not_contains "$out" "delete it"
}
test_dns_txt_query_failure_is_not_a_pass() { ep_setup; export STUB_DIG_FAIL_TYPE=TXT; ep dns; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT RUN dig TXT"; }
test_dns_appended_query_failure_is_not_a_pass() { ep_setup; export STUB_DIG_FAIL_APPENDED=1; ep dns; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT RUN dig (appended"; }
test_dns_appended_other_value_is_only_a_note() {
  ep_setup; export STUB_DIG_APPENDED=1 STUB_DIG_APPENDED_VALUE=_other.example.com.; ep dns; assert_status "$rc" 0 "$out"; assert_contains "$out" "answers something else"; assert_not_contains "$out" "APPENDED:"
}
test_dns_nxdomain_fails() { ep_setup; export STUB_DIG_STATUS=NXDOMAIN; ep dns; assert_nonzero "$rc"; assert_contains "$out" "NXDOMAIN"; }
test_dns_both_cert_lists_empty_is_a_failure() {
  ep_setup; printf 'None' > "$SB/resp/any.us-east-1.acm.list-certificates"; printf 'None' > "$SB/resp/any.ap-southeast-1.acm.list-certificates"
  ep dns; assert_nonzero "$rc"; assert_contains "$out" "nothing to check"
}
test_dns_walks_past_private_zone_to_public_parent() {
  ep_setup; printf '/hostedzone/Z9\tlab.example.net.\tTrue\n/hostedzone/Z1\texample.net.\tFalse' > "$SB/resp/any.any.route53.list-hosted-zones"
  ep dns; assert_status "$rc" 0 "$out"; assert_contains "$out" "public zone example.net"; assert_contains "$out" "private zone lab.example.net"
}
test_direct_connected_but_silent_is_not_a_drop() { ep_setup DOMAIN_NAME=; export STUB_CURL_RC=28 STUB_CURL_CODE=000 STUB_CURL_TC=0.031000; ep direct; assert_status "$rc" 1 "$out"; assert_contains "$out" "port is OPEN"; }
test_direct_refused_wording_is_careful() { ep_setup DOMAIN_NAME=; export STUB_CURL_RC=7 STUB_CURL_CODE=000; ep direct; assert_status "$rc" 1 "$out"; assert_not_contains "$out" "host was reached"; assert_contains "$out" "does not prove"; }

# ---- tls-drill.sh (real openssl, files in the sandbox) ----
td() { out=$(TLS_DRILL_DIR="$SB/tls" /bin/bash "$LABS_DIR/day04/tls-drill.sh" "$@" 2>&1) && rc=0 || rc=$?; }
test_tls_make_check_cases() {
  td make; assert_status "$rc" 0 "$out"
  td check good; assert_status "$rc" 0 "$out"; assert_contains "$out" "RESULT: accepted"
  td check nochain; assert_status "$rc" 1 "$out"; assert_contains "$out" "unable to get local issuer"
  td check short; assert_status "$rc" 1 "$out"; assert_contains "$out" "expired"
  td check good wrong.opslab.test; assert_status "$rc" 1 "$out"; assert_contains "$out" "NOT listed"
}
test_tls_keys_are_private_and_make_resumes() {
  td make; assert_status "$rc" 0 "$out"
  m=$(stat -f %Lp "$SB/tls/leaf.key" 2>/dev/null || stat -c %a "$SB/tls/leaf.key"); assert_eq "$m" 600
  rm -f "$SB/tls/short.pem" "$SB/tls/chain-short.pem" "$SB/tls/leaf.pem" "$SB/tls/chain.pem"
  td make; assert_status "$rc" 0 "$out"; [ -f "$SB/tls/short.pem" ] && [ -f "$SB/tls/chain-short.pem" ] && [ -f "$SB/tls/leaf.pem" ] && [ -f "$SB/tls/chain.pem" ] || fail "make did not rebuild the missing files"
  td check good; assert_status "$rc" 0 "$out"
}
test_tls_serve_refuses_libressl_and_client_fails_without_server() {
  td make
  case "$(/usr/bin/openssl version)" in LibreSSL*) td serve good 18999; assert_nonzero "$rc"; assert_contains "$out" "may listen" ;; esac
  td client 18999; assert_nonzero "$rc"
}


# ---- review round 3 ----
test_dns_txt_at_the_cname_target_is_not_a_clash() {
  ep_setup; export STUB_DIG_TXT_AT_TARGET=somebody-elses-txt; ep dns; assert_status "$rc" 0 "$out"; assert_contains "$out" "TXT at the same name: none"
}
test_dns_txt_owner_compared_case_and_dot_insensitively() { # the answer prints the owner in upper case with a trailing dot; only that certificate's name matches
  ep_setup; export STUB_DIG_TXT=v=spf1 STUB_DIG_TXT_OWNER=_ABC.LAB.EXAMPLE.NET.; ep dns; assert_nonzero "$rc"; assert_contains "$out" "TXT at the same name: yes"
}
test_dns_blocked_public_resolver_is_not_a_pass() { ep_setup; export STUB_DIG_FAIL_RESOLVER=1; ep dns; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT RUN dig @8.8.8.8"; }
test_tls_serve_refusal_prints_brew_commands_and_runs_nothing() {
  case "$(/usr/bin/openssl version)" in LibreSSL*) ;; *) return 0 ;; esac
  printf '#!/bin/bash\necho "brew $*" >> "%s/brew.log"\necho /fake/prefix\n' "$SB" > "$SB/bin/brew"; chmod +x "$SB/bin/brew"
  export OPENSSL_BIN=/usr/bin/openssl
  td make; assert_status "$rc" 0 "$out"
  td serve good 18999; assert_status "$rc" 1 "$out"
  [ ! -e "$SB/brew.log" ] || fail "brew was called: $(cat "$SB/brew.log")"
  assert_contains "$out" 'brew install openssl@3'
  assert_contains "$out" 'export OPENSSL_BIN="$(brew --prefix openssl@3)/bin/openssl"'
}
test_tls_make_refuses_a_missing_key() {
  td make; assert_status "$rc" 0 "$out"
  rm -f "$SB/tls/leaf.key"; td make; assert_nonzero "$rc"; assert_contains "$out" "a key is missing: run clean, then make"
  td make >/dev/null; rm -f "$SB/tls/ca.key"; td make; assert_nonzero "$rc"; assert_contains "$out" "a key is missing"
}

# ---- certs, status: read-only and guarded ----
test_certs_and_status_read_only() {
  ep_setup; ep certs; assert_status "$rc" 0 "$out"; assert_contains "$out" "== ACM use1"
  printf '{"Status":"Deployed"}' > "$SB/resp/any.any.cloudfront.get-distribution"
  ep status; assert_status "$rc" 0 "$out"; assert_no_mutating
}
test_wait_returns_when_deployed() {
  ep_setup; printf 'Deployed' > "$SB/resp/any.any.cloudfront.get-distribution"; ep wait; assert_status "$rc" 0 "$out"; assert_contains "$out" "is Deployed"
}
test_null_output_dies() { ep_setup; export STUB_TF_JSON='{}'; ep headers /x 1; assert_nonzero "$rc"; assert_contains "$out" "is null"; }
test_usage_errors() { ep_setup; ep; assert_status "$rc" 2; ep bogus; assert_status "$rc" 2; ep headers; assert_status "$rc" 2; }
