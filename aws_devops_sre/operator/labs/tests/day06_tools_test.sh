# Tests for labs/day06/lockdown.sh. Sourced by run.sh; sandbox with stub aws, terraform and dig, real jq.
L6=$LABS_DIR/day06/lockdown.sh

l6_setup() {
  write_env ENABLE_ACCOUNT_B=false DOMAIN_NAME= "$@"
  mkdir -p "$SB/resp"
  export STUB_RESP="$SB/resp"
  export STUB_TF_JSON='{"alb_arn":{"value":"arn:aws:elasticloadbalancing:ap-southeast-1:444444444444:loadbalancer/app/opslab-alb/abc"},"alb_sg_id":{"value":"sg-0stub"},"alb_dns_name":{"value":"internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com"},"distribution_id":{"value":"E1STUB"},"vpc_origin_id":{"value":"vo-1stub"}}'
  printf 'internal\tactive\tinternal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com' > "$SB/resp/any.any.elbv2.describe-load-balancers"
  printf '%s' '{"SecurityGroups":[{"IpPermissions":[{"IpProtocol":"tcp","FromPort":80,"ToPort":80,"PrefixListIds":[{"PrefixListId":"pl-0stub"}],"IpRanges":[]}]}]}' > "$SB/resp/any.any.ec2.describe-security-groups"
  printf 'com.amazonaws.global.cloudfront.origin-facing' > "$SB/resp/any.any.ec2.describe-managed-prefix-lists"
  printf '%s' '[{"Domain":"internal-opslab-alb-1.ap-southeast-1.elb.amazonaws.com","Custom":null,"VpcOrigin":"vo-1stub"}]' > "$SB/resp/any.any.cloudfront.get-distribution"
  printf 'Deployed\thttp-only\t80\t443' > "$SB/resp/any.any.cloudfront.get-vpc-origin"
  printf '#!/bin/bash\nexit 0\n' > "$SB/bin/sleep"
  cat > "$SB/bin/dig" <<'EOS'
#!/bin/bash
echo "dig $*" >> "${STUB_LOG:-/dev/null}.dig"
[ "${STUB_DIG_FAIL:-}" = 1 ] && { echo ";; connection timed out" >&2; exit 9; }
[ -z "${STUB_DIG_ANSWER:-}" ] || printf '%s\n' $STUB_DIG_ANSWER
exit 0
EOS
  chmod +x "$SB/bin/sleep" "$SB/bin/dig"
  export STUB_DIG_ANSWER="10.0.101.5 10.0.102.7"
}
l6() { out=$(/bin/bash "$L6" "$@" 2>&1) && rc=0 || rc=$?; }

# ---- state ----
test_state_locked_down_passes() {
  l6_setup; l6 state; assert_status "$rc" 0 "$out"
  assert_contains "$out" "internal"; assert_contains "$out" "tcp 80-80  prefix lists=pl-0stub"; assert_contains "$out" "pl-0stub is 'com.amazonaws.global.cloudfront.origin-facing'"
  assert_contains "$out" "vpc origin id=vo-1stub"; assert_contains "$out" "Deployed"; assert_not_contains "$out" "OPEN TO THE WORLD"; assert_no_mutating
}
test_state_world_open_rule_fails() {
  l6_setup; printf '%s' '{"SecurityGroups":[{"IpPermissions":[{"IpProtocol":"tcp","FromPort":80,"ToPort":80,"PrefixListIds":[],"IpRanges":[{"CidrIp":"0.0.0.0/0"}]}]}]}' > "$SB/resp/any.any.ec2.describe-security-groups"
  l6 state; assert_status "$rc" 1 "$out"; assert_contains "$out" "OPEN TO THE WORLD"
}
test_state_without_vpc_origin_says_so() {
  l6_setup; printf '%s' '[{"Domain":"opslab-alb.elb.example","Custom":"http-only","VpcOrigin":null}]' > "$SB/resp/any.any.cloudfront.get-distribution"
  l6 state; assert_status "$rc" 0 "$out"; assert_contains "$out" "no VPC origin on the distribution"; assert_contains "$out" "custom origin protocol=http-only"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "get-vpc-origin"
}
test_state_vpc_origin_read_failure_fails() { l6_setup; echo 'ERR:AccessDenied' > "$SB/resp/any.any.cloudfront.get-vpc-origin"; l6 state; assert_status "$rc" 1 "$out"; assert_contains "$out" "COULD NOT READ the VPC origin"; }
test_state_alb_read_failure_fails() { l6_setup; echo 'ERR:LoadBalancerNotFound' > "$SB/resp/any.any.elbv2.describe-load-balancers"; l6 state; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT READ the ALB"; }
test_state_prefix_list_read_failure_fails() { l6_setup; echo 'ERR:InvalidPrefixListID' > "$SB/resp/any.any.ec2.describe-managed-prefix-lists"; l6 state; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT READ prefix list"; }
test_state_null_output_dies() { l6_setup; export STUB_TF_JSON='{}'; l6 state; assert_nonzero "$rc"; assert_contains "$out" "is null"; }
test_state_account_failure_reads_nothing() {
  l6_setup; export STUB_ACCOUNT=999999999999; l6 state; assert_nonzero "$rc"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "elbv2"; assert_not_contains "$(cat "$STUB_LOG.sv")" "cloudfront"
}

# ---- dns ----
test_dns_private_addresses_pass() { l6_setup; l6 dns; assert_status "$rc" 0 "$out"; assert_contains "$out" "10.0.101.5  private"; assert_contains "$out" "internal ALB"; }
test_dns_public_address_fails() { l6_setup; export STUB_DIG_ANSWER="203.0.113.10 10.0.1.1"; l6 dns; assert_status "$rc" 1 "$out"; assert_contains "$out" "203.0.113.10  PUBLIC"; }
test_dns_172_ranges_are_checked_exactly() { l6_setup; export STUB_DIG_ANSWER="172.32.0.1"; l6 dns; assert_status "$rc" 1 "$out"; export STUB_DIG_ANSWER="172.31.0.1"; l6 dns; assert_status "$rc" 0 "$out"; }
test_dns_no_answer_is_not_a_pass() { l6_setup; export STUB_DIG_ANSWER=; l6 dns; assert_status "$rc" 2 "$out"; assert_contains "$out" "no IPv4 address"; }
test_dns_cname_line_is_ignored() { l6_setup; export STUB_DIG_ANSWER="alias.example.net. 10.0.1.1"; l6 dns; assert_status "$rc" 0 "$out"; assert_not_contains "$out" "alias.example.net"; }
test_dns_dig_failure_fails() { l6_setup; export STUB_DIG_FAIL=1; l6 dns; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT RUN dig"; }

# ---- wait-origin ----
test_wait_origin_returns_when_deployed() { l6_setup; printf 'Deployed' > "$SB/resp/any.any.cloudfront.get-vpc-origin"; l6 wait-origin; assert_status "$rc" 0 "$out"; assert_contains "$out" "VPC origin is Deployed"; }
test_wait_origin_gives_up_after_twenty_minutes() {
  l6_setup; printf 'InProgress' > "$SB/resp/any.any.cloudfront.get-vpc-origin"; l6 wait-origin; assert_nonzero "$rc"; assert_contains "$out" "still not Deployed after 20 minutes"
  assert_eq "$(/usr/bin/grep -c 'get-vpc-origin' "$STUB_LOG")" 60
}
test_wait_origin_read_error_fails() { l6_setup; echo 'ERR:AccessDenied' > "$SB/resp/any.any.cloudfront.get-vpc-origin"; l6 wait-origin; assert_nonzero "$rc"; }
test_wait_origin_null_id_dies() { l6_setup; export STUB_TF_JSON='{"distribution_id":{"value":"E1"}}'; l6 wait-origin; assert_nonzero "$rc"; assert_contains "$out" "vpc_origin_id' is null"; }
test_usage_errors() { l6_setup; l6; assert_status "$rc" 2; l6 bogus; assert_status "$rc" 2; l6 state extra; assert_status "$rc" 2; }

# ---- review round 1 ----
l6_sg() { printf '%s' "$1" > "$SB/resp/any.any.ec2.describe-security-groups"; }
test_state_ipv6_world_rule_fails() {
  l6_setup; l6_sg '{"SecurityGroups":[{"IpPermissions":[{"IpProtocol":"tcp","FromPort":80,"ToPort":80,"PrefixListIds":[{"PrefixListId":"pl-0stub"}],"IpRanges":[],"Ipv6Ranges":[{"CidrIpv6":"::/0"}]}]}]}'
  l6 state; assert_status "$rc" 1 "$out"; assert_contains "$out" "OPEN TO THE WORLD"; assert_contains "$out" "ipv6=::/0"
}
test_state_other_cidr_is_not_the_prefix_list() {
  l6_setup; l6_sg '{"SecurityGroups":[{"IpPermissions":[{"IpProtocol":"tcp","FromPort":80,"ToPort":80,"PrefixListIds":[{"PrefixListId":"pl-0stub"}],"IpRanges":[{"CidrIp":"198.51.100.0/24"}],"Ipv6Ranges":[]}]}]}'
  l6 state; assert_status "$rc" 1 "$out"; assert_contains "$out" "NOT THE PREFIX LIST"; assert_not_contains "$out" "OPEN TO THE WORLD"
}
test_state_security_group_source_is_printed() {
  l6_setup; l6_sg '{"SecurityGroups":[{"IpPermissions":[{"IpProtocol":"tcp","FromPort":80,"ToPort":80,"PrefixListIds":[],"IpRanges":[],"Ipv6Ranges":[],"UserIdGroupPairs":[{"GroupId":"sg-0svc"}]}]}]}'
  l6 state; assert_status "$rc" 0 "$out"; assert_contains "$out" "source groups=sg-0svc"; assert_contains "$out" "security-group source is present"
}
test_state_prefix_list_only_prints_no_warning() {
  l6_setup; l6 state; assert_status "$rc" 0 "$out"; assert_not_contains "$out" "NOT THE PREFIX LIST"; assert_not_contains "$out" "OPEN TO THE WORLD"; assert_contains "$out" "ipv6=  source groups="
}
test_state_empty_security_group_list_dies() { l6_setup; l6_sg '{"SecurityGroups":[]}'; l6 state; assert_nonzero "$rc"; assert_contains "$out" "returned no group"; assert_not_contains "$out" "== distribution"; }
test_state_origin_status_none_fails() { l6_setup; printf 'None\tNone\tNone\tNone' > "$SB/resp/any.any.cloudfront.get-vpc-origin"; l6 state; assert_status "$rc" 1 "$out"; assert_contains "$out" "no status"; }
test_state_origin_status_empty_fails() { l6_setup; : > "$SB/resp/any.any.cloudfront.get-vpc-origin"; l6 state; assert_status "$rc" 1 "$out"; assert_contains "$out" "no status"; }
test_wait_origin_status_none_dies() { l6_setup; printf 'None' > "$SB/resp/any.any.cloudfront.get-vpc-origin"; l6 wait-origin; assert_nonzero "$rc"; assert_contains "$out" "no status"; assert_eq "$(/usr/bin/grep -c 'get-vpc-origin' "$STUB_LOG")" 1; }
test_state_prefix_list_name_failure_is_not_ignored() { l6_setup; echo 'ERR:Throttling' > "$SB/resp/any.any.ec2.describe-managed-prefix-lists"; l6 state; assert_nonzero "$rc"; assert_contains "$out" "COULD NOT READ prefix list"; }

# ---- review round 2 ----
test_state_no_ingress_rules_fails() {
  l6_setup; l6_sg '{"SecurityGroups":[{"IpPermissions":[]}]}'
  l6 state; assert_status "$rc" 1 "$out"; assert_contains "$out" "no ingress rule: CloudFront cannot reach the ALB"
}
test_state_missing_ingress_key_fails() {
  l6_setup; l6_sg '{"SecurityGroups":[{"GroupId":"sg-0stub"}]}'
  l6 state; assert_status "$rc" 1 "$out"; assert_contains "$out" "no ingress rule: CloudFront cannot reach the ALB"
}
test_state_other_prefix_list_fails() {
  l6_setup; printf 'com.amazonaws.ap-southeast-1.s3' > "$SB/resp/any.any.ec2.describe-managed-prefix-lists"
  l6 state; assert_status "$rc" 1 "$out"; assert_contains "$out" "NOT THE CLOUDFRONT PREFIX LIST"
}
test_state_unnamed_prefix_list_fails() {
  l6_setup; printf 'None' > "$SB/resp/any.any.ec2.describe-managed-prefix-lists"
  l6 state; assert_status "$rc" 1 "$out"; assert_contains "$out" "NOT THE CLOUDFRONT PREFIX LIST"
}
test_state_cloudfront_prefix_list_passes() { l6_setup; l6 state; assert_status "$rc" 0 "$out"; assert_not_contains "$out" "NOT THE CLOUDFRONT PREFIX LIST"; assert_not_contains "$out" "no ingress rule"; }
test_state_alb_answer_none_fails() {
  l6_setup; printf 'None\tNone\tNone' > "$SB/resp/any.any.elbv2.describe-load-balancers"
  l6 state; assert_nonzero "$rc"; assert_contains "$out" "no load balancer"
}
test_state_alb_empty_answer_fails() { l6_setup; : > "$SB/resp/any.any.elbv2.describe-load-balancers"; l6 state; assert_nonzero "$rc"; assert_contains "$out" "no load balancer"; }

test_w1_lockdown_has_no_internal_process_words() {
  if /usr/bin/grep -n 'brief' "$L6"; then fail "lockdown.sh names a brief"; fi
}
