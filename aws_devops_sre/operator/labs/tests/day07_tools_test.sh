# Tests for labs/day07/{ladder,cost}.sh (Task 15). Sourced by run.sh; each test runs in a sandbox
# with the stub aws and terraform. No real AWS, no network.
D7=$LABS_DIR/day07

d7_setup() {
  write_env
  export LAB_OUT_DIR="$SB/out"; mkdir -p "$LAB_OUT_DIR" "$SB/resp" "$SB/tfout"
  export STUB_RESP="$SB/resp" STUB_TF_OUT="$SB/tfout"
  cat > "$SB/tfout/base.json" <<'JSON'
{"vpc_a_cidr":{"value":"10.60.0.0/16"},"vpc_b_cidr":{"value":"10.61.0.0/16"},
 "rt_public_a_id":{"value":"rtb-pub"},"rt_private_a_ids":{"value":["rtb-p1","rtb-p2"]},"rt_b_id":{"value":"rtb-b"},
 "public_subnet_ids":{"value":["subnet-pub1","subnet-pub2"]},"private_subnet_ids":{"value":["subnet-a1","subnet-a2"]},"subnets_b":{"value":["subnet-b1","subnet-b2"]}}
JSON
  cat > "$SB/tfout/service.json" <<'JSON'
{"alb_sg_id":{"value":"sg-alb"},"partner_nlb_sg_id":{"value":"sg-nlb"},"task_sg_id":{"value":"sg-task"},"partner_sg_id":{"value":"sg-partner"}}
JSON
  cat > "$SB/tfout/xacct.json" <<'JSON'
{"connection_type":{"value":"peering"},"connection_id":{"value":"pcx-1"},
 "a_to_b_url":{"value":"http://partner.opslab.internal"},"b_to_a_url":{"value":"http://team.opslab.internal"}}
JSON
}
# d7_strict: put a validating wrapper in front of the stub aws. The real tool rejects a wrong or foreign id and a
# malformed --query, so the stub does too: ids must belong to the account of the profile that asks.
d7_strict() {
  mv "$SB/bin/aws" "$SB/bin/aws.real"
  cat > "$SB/bin/aws" <<'WRAP'
#!/bin/bash
prof=; verb=; svc=; args=("$@")
i=0
while [ $i -lt $# ]; do
  a=${args[$i]}
  case "$a" in
    --profile) prof=${args[$((i+1))]} ;;
    --query) q=${args[$((i+1))]}
      bt=${q//[^\`]/}; [ $(( ${#bt} % 2 )) -eq 0 ] || { echo "stub: --query has an odd number of backticks: $q" >&2; exit 252; }
      for pair in '[]' '()' '{}'; do o=${q//[^${pair:0:1}]/}; c=${q//[^${pair:1:1}]/}; [ ${#o} -eq ${#c} ] || { echo "stub: --query unbalanced $pair: $q" >&2; exit 252; }; done
      qs=${q//[^\']/}; [ $(( ${#qs} % 2 )) -eq 0 ] || { echo "stub: --query odd quotes: $q" >&2; exit 252; } ;;
  esac
  i=$((i+1))
done
svc=; verb=; skip=0
for a in "$@"; do
  if [ $skip -eq 1 ]; then skip=0; continue; fi
  case "$a" in --profile|--region|--query|--output) skip=1; continue ;; --*) continue ;; esac
  if [ -z "$svc" ]; then svc=$a; elif [ -z "$verb" ]; then verb=$a; fi
done
who=A; [ "$prof" = lab-b ] && who=B
# every identifier of --query must be a field of the CLI reference output for this verb (a renamed field fails here)
if [ -n "${q:-}" ]; then
  case "$svc $verb" in
    "ec2 describe-vpc-peering-connections") allow="VpcPeeringConnections VpcPeeringConnectionId Status Code RequesterVpcInfo AccepterVpcInfo CidrBlock OwnerId" ;;
    "ec2 describe-transit-gateway-vpc-attachments") allow="TransitGatewayVpcAttachments TransitGatewayAttachmentId VpcOwnerId VpcId State" ;;
    "ec2 describe-transit-gateway-route-tables") allow="TransitGatewayRouteTables TransitGatewayRouteTableId" ;;
    "ec2 get-transit-gateway-route-table-associations") allow="Associations TransitGatewayAttachmentId ResourceId State" ;;
    "ec2 get-transit-gateway-route-table-propagations") allow="TransitGatewayRouteTablePropagations TransitGatewayAttachmentId ResourceId State" ;;
    "ec2 search-transit-gateway-routes") allow="Routes DestinationCidrBlock Type State TransitGatewayAttachments TransitGatewayAttachmentId" ;;
    "ram get-resource-share-invitations") allow="resourceShareInvitations resourceShareName status senderAccountId" ;;
    "ec2 describe-subnets") allow="Subnets SubnetId AvailabilityZone AvailabilityZoneId CidrBlock" ;;
    "route53 list-hosted-zones-by-name") allow="HostedZones Name Id" ;;
    "route53 list-resource-record-sets") allow="ResourceRecordSets Type Name TTL ResourceRecords Value" ;;
    "ec2 describe-route-tables") allow="RouteTables Routes DestinationCidrBlock VpcPeeringConnectionId TransitGatewayId State" ;;
    "ec2 describe-security-group-rules") allow="SecurityGroupRules IsEgress IpProtocol FromPort ToPort CidrIpv4 CidrIpv6 PrefixListId ReferencedGroupInfo GroupId UserId" ;;
    "ec2 describe-network-acls") allow="NetworkAcls Entries Egress RuleNumber RuleAction Protocol CidrBlock PortRange From To" ;;
    "ec2 describe-security-group-references") allow="SecurityGroupReferenceSet GroupId ReferencingVpcId VpcPeeringConnectionId TransitGatewayId" ;;
    *) allow="" ;;
  esac
  if [ -n "$allow" ]; then
    for w in $(printf '%s' "$q" | sed "s/'[^']*'//g; s/\`[^\`]*\`//g" | /usr/bin/grep -oE '[A-Za-z][A-Za-z0-9]*'); do
      case " $allow " in *" $w "*) ;; *) echo "stub: --query field '$w' is not a field of the $svc $verb output (allowed: $allow)" >&2; exit 252 ;; esac
    done
  fi
fi
ok() { case " $1 " in *" $2 "*) return 0 ;; esac; echo "stub: $svc $verb refused: '$2' is not an id of account $who (allowed: $1)" >&2; exit 254; }
val() { local k=$1 n=${#args[@]} j; for ((j=0;j<n;j++)); do [ "${args[$j]}" = "$k" ] && { echo "${args[$((j+1))]}"; return; }; done; }
case "$svc $verb" in
  "ec2 describe-security-group-references") g=$(val --group-id); if [ $who = A ]; then ok "sg-task" "$g"; else ok "sg-partner" "$g"; fi ;;
  "ec2 describe-security-group-rules") f=$(val --filters); g=${f#Name=group-id,Values=}; if [ $who = A ]; then ok "sg-alb" "$g"; else ok "sg-nlb" "$g"; fi ;;
  "ec2 describe-route-tables") r=$(val --route-table-ids); if [ $who = A ]; then ok "rtb-pub rtb-p1 rtb-p2" "$r"; else ok "rtb-b" "$r"; fi
    f="$(dirname "$0")/../rt/$who.$r"
    if [ -f "$f" ]; then
      echo "aws $*" >> "$STUB_LOG"; echo "$svc $verb" >> "$STUB_LOG.sv"; echo "$who|ap-southeast-1|$svc $verb" >> "$STUB_LOG.ctx"
      b=$(cat "$f"); case "$b" in ERR:*) echo "${b#ERR:}" >&2; exit 254 ;; esac
      printf '%s' "$b"; [ -z "$b" ] || echo; exit 0
    fi ;;
  "ec2 describe-vpc-peering-connections") r=$(val --vpc-peering-connection-ids); ok "pcx-1" "$r" ;;
  "ec2 describe-transit-gateway-vpc-attachments"|"ec2 describe-transit-gateway-route-tables") f=$(val --filters); ok "Name=transit-gateway-id,Values=tgw-1" "$f" ;;
  "ec2 get-transit-gateway-route-table-associations"|"ec2 get-transit-gateway-route-table-propagations"|"ec2 search-transit-gateway-routes") g=$(val --transit-gateway-route-table-id); ok "tgw-rtb-1" "$g"; f=$(val --filters); [ "$verb" != search-transit-gateway-routes ] || [ -n "$f" ] || { echo "stub: --filters is required" >&2; exit 254; } ;;
  "ec2 describe-network-acls") f=$(val --filters); if [ $who = A ]; then ok "Name=association.subnet-id,Values=subnet-pub1,subnet-pub2,subnet-a1,subnet-a2" "$f"; else ok "Name=association.subnet-id,Values=subnet-b1,subnet-b2" "$f"; fi ;;
esac
exec "$(dirname "$0")/aws.real" "$@"
WRAP
  chmod +x "$SB/bin/aws"
}
# d7_rt WHO TABLE TEXT: the canned answer of one route table (needs d7_strict)
d7_rt() { mkdir -p "$SB/rt"; printf '%s' "$3" > "$SB/rt/$1.$2"; }
d7_rt_all_good() {
  d7_rt A rtb-pub 'pcx-1	None	active'; d7_rt A rtb-p1 'pcx-1	None	active'; d7_rt A rtb-p2 'pcx-1	None	active'; d7_rt B rtb-b 'pcx-1	None	active'
}
# d7_failn N: make the Nth aws call (sts excluded) fail with "InjectedFailure"; d7_count prints how many calls a run made
d7_failn() {
  mv "$SB/bin/aws" "$SB/bin/aws.inner"; : > "$SB/count"
  cat > "$SB/bin/aws" <<'WRAP'
#!/bin/bash
case " $* " in *" sts get-caller-identity "*) exec "$(dirname "$0")/aws.inner" "$@" ;; esac
d=$(dirname "$0")/..
n=$(cat "$d/count"); n=$((n+1)); echo "$n" > "$d/count"
if [ "$n" = "$(cat "$d/failn" 2>/dev/null)" ]; then echo "An error occurred (InjectedFailure) when calling call number $n" >&2; exit 254; fi
exec "$(dirname "$0")/aws.inner" "$@"
WRAP
  chmod +x "$SB/bin/aws"; echo "${1:-0}" > "$SB/failn"
}
d7() { out=$(/bin/bash "$@" 2>&1 < /dev/null) && rc=0 || rc=$?; }
d7_verbs() { sort -u "$STUB_LOG.sv" | tr '\n' ';'; }

test_d7_ladder_needs_account_b_and_calls_nothing() {
  d7_setup; write_env ENABLE_ACCOUNT_B=false
  d7 "$D7/ladder.sh" conn
  assert_nonzero "$rc"; assert_contains "$out" "ENABLE_ACCOUNT_B"
  [ ! -s "$STUB_LOG" ] || fail "an aws call happened: $(cat "$STUB_LOG")"
}
test_d7_ladder_wrong_account_refuses_before_any_describe() {
  d7_setup; export STUB_ACCOUNT=999999999999
  d7 "$D7/ladder.sh" routes
  assert_nonzero "$rc"; assert_contains "$out" "999999999999"
  assert_not_contains "$(cat "$STUB_LOG")" "describe-route-tables"
}
test_d7_ladder_usage() {
  d7_setup
  d7 "$D7/ladder.sh"; assert_status "$rc" 2
  d7 "$D7/ladder.sh" nonsense; assert_status "$rc" 2
  d7 "$D7/ladder.sh" conn extra; assert_status "$rc" 2
}
test_d7_outputs_say_null_when_no_toggle() {
  d7_setup; echo '{}' > "$SB/tfout/xacct.json"
  d7 "$D7/ladder.sh" outputs
  assert_status "$rc" 0 "$out"; assert_contains "$out" "no toggle is on"
}
test_d7_conn_without_a_toggle_says_what_to_do() {
  d7_setup; echo '{}' > "$SB/tfout/xacct.json"
  d7 "$D7/ladder.sh" conn
  assert_nonzero "$rc"; assert_contains "$out" "no connection toggle is on"
}
test_d7_routes_all_present_exit_0() {
  d7_setup; d7_strict; d7_rt_all_good
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 0 "$out"; assert_contains "$out" "active route to the current connection (pcx-1)"
  assert_not_contains "$out" "MISSING"
}
# M11: every table of rt_private_a_ids, the public one and B's are asked, each by its own id and by its own account
test_d7_routes_asks_every_table_in_both_accounts() {
  d7_setup; d7_strict; d7_rt_all_good
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 0 "$out"
  local t
  for t in rtb-pub rtb-p1 rtb-p2 rtb-b; do assert_contains "$(cat "$STUB_LOG")" "--route-table-ids $t"; done
  [ "$(/usr/bin/grep -c -- '--route-table-ids rtb-p1' "$STUB_LOG")" = 1 ] || fail "rtb-p1 asked $(/usr/bin/grep -c -- '--route-table-ids rtb-p1' "$STUB_LOG") times"
  assert_contains "$(cat "$STUB_LOG")" "DestinationCidrBlock=='10.61.0.0/16'"
  assert_contains "$(cat "$STUB_LOG")" "DestinationCidrBlock=='10.60.0.0/16'"
  [ "$(/usr/bin/grep -c '^A|.*|ec2 describe-route-tables' "$STUB_LOG.ctx")" = 3 ] || fail "A tables: $(cat "$STUB_LOG.ctx")"
  [ "$(/usr/bin/grep -c '^B|.*|ec2 describe-route-tables' "$STUB_LOG.ctx")" = 1 ] || fail "B tables: $(cat "$STUB_LOG.ctx")"
}
test_d7_routes_a_missing_forward_route_in_a_private_table_exit_3() {
  d7_setup; d7_strict; d7_rt_all_good; d7_rt A rtb-p2 ''
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 3 "$out"; assert_contains "$out" "rtb-p2  MISSING"
  assert_not_contains "$out" "every route table checked"
}
test_d7_routes_a_missing_forward_route_in_the_public_table_exit_3() {
  d7_setup; d7_strict; d7_rt_all_good; d7_rt A rtb-pub ''
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 3 "$out"; assert_contains "$out" "rtb-pub  MISSING"
}
test_d7_routes_a_blackhole_route_is_not_fine() {
  d7_setup; d7_strict; d7_rt_all_good; d7_rt A rtb-p1 'pcx-1	None	blackhole'
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 3 "$out"; assert_contains "$out" "DEAD (state blackhole"
  assert_not_contains "$out" "every route table checked"
}
test_d7_routes_a_route_to_an_old_connection_is_not_fine() {
  d7_setup; d7_strict; d7_rt_all_good; d7_rt B rtb-b 'pcx-old	None	active'
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 3 "$out"; assert_contains "$out" "STALE (target pcx-old, current connection is pcx-1)"
}
test_d7_routes_tgw_route_to_the_current_gateway_is_fine_and_a_pcx_route_is_stale() {
  d7_setup; d7_strict
  cat > "$SB/tfout/xacct.json" <<'JSON'
{"connection_type":{"value":"tgw"},"connection_id":{"value":"tgw-1"}}
JSON
  local t; for t in rtb-pub rtb-p1 rtb-p2; do d7_rt A $t 'None	tgw-1	active'; done; d7_rt B rtb-b 'None	tgw-1	active'
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 0 "$out"
  d7_rt B rtb-b 'pcx-1	None	active'
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 3 "$out"; assert_contains "$out" "STALE"
}
test_d7_routes_text_none_for_a_table_is_a_failure_to_check() {
  d7_setup; d7_strict; d7_rt_all_good; d7_rt A rtb-p1 'None'
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 1 "$out"; assert_contains "$out" "COULD NOT READ"
  assert_not_contains "$out" "every route table checked"
}
test_d7_routes_missing_return_route_exit_3() {
  d7_setup; d7_strict; d7_rt_all_good; d7_rt B rtb-b ''
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 3 "$out"; assert_contains "$out" "rtb-b  MISSING"
  assert_not_contains "$out" "every route table checked"
}
test_d7_routes_cannot_check_is_not_reported_as_fine() {
  d7_setup; d7_strict; d7_rt_all_good
  d7_rt B rtb-b 'ERR:An error occurred (UnauthorizedOperation) when calling the DescribeRouteTables operation'
  d7 "$D7/ladder.sh" routes
  assert_status "$rc" 1 "$out"; assert_not_contains "$out" "every route table checked"
}
test_d7_conn_peering_asks_both_accounts() {
  d7_setup; d7_strict
  printf 'pcx-1\tactive\t10.60.0.0/16\t10.61.0.0/16\t555555555555' > "$SB/resp/any.any.ec2.describe-vpc-peering-connections"
  d7 "$D7/ladder.sh" conn
  assert_status "$rc" 0 "$out"; assert_contains "$out" "seen from A"; assert_contains "$out" "seen from B"
  [ "$(/usr/bin/grep -c '^[AB]|.*|ec2 describe-vpc-peering-connections' "$STUB_LOG.ctx")" = 2 ] || fail "ctx: $(cat "$STUB_LOG.ctx")"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|ec2 describe-vpc-peering-connections"
}
d7_tgw_fixtures() {
  printf 'tgw-attach-1\t555555555555\tvpc-b\tpendingAcceptance' > "$SB/resp/any.any.ec2.describe-transit-gateway-vpc-attachments"
  printf 'tgw-rtb-1' > "$SB/resp/A.any.ec2.describe-transit-gateway-route-tables"
  printf 'tgw-attach-1\tvpc-b\tassociated' > "$SB/resp/A.any.ec2.get-transit-gateway-route-table-associations"
  printf 'tgw-attach-1\tvpc-b\tenabled' > "$SB/resp/A.any.ec2.get-transit-gateway-route-table-propagations"
  printf 'share\tACCEPTED\t444444444444' > "$SB/resp/B.any.ram.get-resource-share-invitations"
  printf '10.60.0.0/16\tpropagated\tactive\ttgw-attach-a\n10.61.0.0/16\tpropagated\tactive\ttgw-attach-b' > "$SB/resp/A.any.ec2.search-transit-gateway-routes"
}
d7_sg_fixtures() {
  printf 'tcp\t80\t80\t10.61.0.0/16\tNone\tNone\tNone\tNone' > "$SB/resp/any.any.ec2.describe-security-group-rules"
  printf 'False\t100\tallow\t6\t10.60.0.0/16\t80\t80\nTrue\t100\tallow\t6\t10.60.0.0/16\t1024\t65535\nTrue\t32767\tdeny\t-1\t0.0.0.0/0\tNone\tNone' > "$SB/resp/any.any.ec2.describe-network-acls"
}
test_d7_conn_tgw_reads_the_ram_invitation_from_b() {
  d7_setup; d7_strict
  cat > "$SB/tfout/xacct.json" <<'JSON'
{"connection_type":{"value":"tgw"},"connection_id":{"value":"tgw-1"}}
JSON
  d7_tgw_fixtures
  d7 "$D7/ladder.sh" conn
  assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|ram get-resource-share-invitations"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|ec2 describe-transit-gateway-vpc-attachments"
}
test_d7_refs_refuses_privatelink() {
  d7_setup; d7_strict
  cat > "$SB/tfout/xacct.json" <<'JSON'
{"connection_type":{"value":"privatelink"},"connection_id":{"value":"vpce-1"}}
JSON
  d7 "$D7/ladder.sh" refs
  assert_nonzero "$rc"; assert_contains "$out" "peering and transit gateway only"
  assert_not_contains "$(cat "$STUB_LOG")" "describe-security-group-references"
}
test_d7_refs_asks_each_account_about_the_group_the_other_side_references() {
  d7_setup; d7_strict
  printf 'sg-task\tvpc-b\tpcx-1\tNone' > "$SB/resp/A.any.ec2.describe-security-group-references"
  d7 "$D7/ladder.sh" refs
  assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_LOG")" "--group-id sg-task"
  assert_contains "$(cat "$STUB_LOG")" "--group-id sg-partner"
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|ap-southeast-1|ec2 describe-security-group-references"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|ec2 describe-security-group-references"
  [ "$(/usr/bin/grep -c -- '--group-id sg-task' "$STUB_LOG")" = 1 ] || fail "sg-task asked more than once"
  assert_contains "$out" "vpc-b"
}
test_d7_refs_works_over_a_transit_gateway_and_prints_its_id() {
  d7_setup; d7_strict
  cat > "$SB/tfout/xacct.json" <<'JSON'
{"connection_type":{"value":"tgw"},"connection_id":{"value":"tgw-1"}}
JSON
  printf 'sg-task\tvpc-b\tNone\ttgw-1' > "$SB/resp/A.any.ec2.describe-security-group-references"
  d7 "$D7/ladder.sh" refs
  assert_status "$rc" 0 "$out"; assert_contains "$out" "tgw-1"
  assert_contains "$(cat "$STUB_LOG")" "TransitGatewayId"
}
test_d7_the_strict_stub_rejects_a_wrong_group_id() {
  d7_setup; d7_strict
  out=$(aws --profile lab-a --region ap-southeast-1 ec2 describe-security-group-references --group-id sg-alb 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "not an id of account A"
  out=$(aws --profile lab-a ec2 describe-subnets --query 'Subnets[[.SubnetId' 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "unbalanced"
}
test_d7_cost_has_a_row_for_tgw_with_nat_that_says_check() {
  d7 "$D7/cost.sh" 1 1
  assert_contains "$(printf '%s\n' "$out" | /usr/bin/grep '^tgw + 1:1 NAT')" "check"
  assert_contains "$(printf '%s\n' "$out" | /usr/bin/grep '^tgw + 1:1 NAT')" "0.1600+"
}
test_d7_every_rung_is_read_only() {
  d7_setup; d7_strict; d7_rt_all_good; d7_sg_fixtures; d7_tgw_fixtures
  printf 'pcx-1\tactive\t10.60.0.0/16\t10.61.0.0/16\t555555555555' > "$SB/resp/any.any.ec2.describe-vpc-peering-connections"
  for c in outputs conn az dns routes sg refs; do d7 "$D7/ladder.sh" $c; done
  cat > "$SB/tfout/xacct.json" <<'JSON'
{"connection_type":{"value":"tgw"},"connection_id":{"value":"tgw-1"}}
JSON
  d7 "$D7/ladder.sh" conn; assert_status "$rc" 0 "$out"
  assert_contains "$(d7_verbs)" "ec2 describe-security-group-rules"
  assert_contains "$(d7_verbs)" "ec2 get-transit-gateway-route-table-propagations"
  local bad
  bad=$(sort -u "$STUB_LOG.sv" | /usr/bin/grep -v -E '^(ec2 (describe-|get-transit-gateway-route-table-(associations|propagations)$|search-transit-gateway-routes$)|route53 list-|ram get-resource-share-invitations$|sts get-caller-identity$)' | tr '\n' ';')
  [ -z "$bad" ] || fail "non-read call(s): $bad"
}
# every aws call of every rung may fail on its own: the rung must then exit non-zero (kills a dropped `|| exit 1`)
test_d7_every_failing_aws_call_fails_its_rung() {
  d7_setup; d7_strict; d7_rt_all_good; d7_sg_fixtures; d7_tgw_fixtures
  printf 'pcx-1\tactive\t10.60.0.0/16\t10.61.0.0/16\t555555555555' > "$SB/resp/any.any.ec2.describe-vpc-peering-connections"
  printf 'sg-task\tvpc-b\tpcx-1\tNone' > "$SB/resp/any.any.ec2.describe-security-group-references"
  printf 'Z1' > "$SB/resp/any.any.route53.list-hosted-zones-by-name"
  printf 'x\t30\ty' > "$SB/resp/any.any.route53.list-resource-record-sets"
  d7_failn 0
  local c t n i calls=0
  for t in peering tgw; do
    cat > "$SB/tfout/xacct.json" <<JSON
{"connection_type":{"value":"$t"},"connection_id":{"value":"$([ $t = peering ] && echo pcx-1 || echo tgw-1)"}}
JSON
    if [ $t = tgw ]; then
      for n in rtb-pub rtb-p1 rtb-p2; do d7_rt A $n 'None	tgw-1	active'; done; d7_rt B rtb-b 'None	tgw-1	active'
    fi
    for c in conn az dns routes sg refs; do
      echo 0 > "$SB/failn"; : > "$SB/count"; d7 "$D7/ladder.sh" $c
      assert_status "$rc" 0 "baseline $t $c: $out"
      n=$(cat "$SB/count")
      [ "$n" -gt 0 ] || fail "$t $c made no aws call"
      i=1
      while [ $i -le $n ]; do
        echo $i > "$SB/failn"; : > "$SB/count"; d7 "$D7/ladder.sh" $c
        [ "$rc" -eq 1 ] || fail "$t $c: call $i of $n failed and the rung exited $rc, wanted 1: $out"
        assert_contains "$out" "InjectedFailure"
        i=$((i+1)); calls=$((calls+1))
      done
    done
  done
  [ "$calls" -gt 25 ] || fail "only $calls injected failures"
}
test_d7_conn_with_no_peering_or_attachment_rows_is_a_failure() {
  d7_setup; d7_strict; : > "$SB/resp/any.any.ec2.describe-vpc-peering-connections"
  d7 "$D7/ladder.sh" conn
  assert_status "$rc" 1 "$out"; assert_contains "$out" "COULD NOT READ"
  cat > "$SB/tfout/xacct.json" <<'JSON'
{"connection_type":{"value":"tgw"},"connection_id":{"value":"tgw-1"}}
JSON
  d7_tgw_fixtures; : > "$SB/resp/B.any.ec2.describe-transit-gateway-vpc-attachments"
  d7 "$D7/ladder.sh" conn
  assert_status "$rc" 1 "$out"; assert_contains "$out" "COULD NOT READ"
}
test_d7_ladder_refuses_a_region_other_than_the_lab_region() {
  d7_setup; write_env REGION=eu-west-1
  d7 "$D7/ladder.sh" az
  assert_nonzero "$rc"; assert_contains "$out" "ap-southeast-1"
  assert_not_contains "$(cat "$STUB_LOG")" "describe-subnets"
}
test_d7_az_uses_each_accounts_own_profile() {
  d7_setup; d7_strict
  d7 "$D7/ladder.sh" az
  assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|ap-southeast-1|ec2 describe-subnets"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|ec2 describe-subnets"
  assert_contains "$(cat "$STUB_LOG")" "--subnet-ids subnet-b1 subnet-b2"
}

test_d7_cost_numbers() {
  d7 "$D7/cost.sh"
  assert_status "$rc" 0 "$out"
  assert_contains "$out" "0.1400"; assert_contains "$out" "0.4400"      # TGW: 2 x 0.07; 3 h + 1 GB
  assert_contains "$out" "0.1636"                                        # PrivateLink B to A: 0.0512 x 3 + 0.01
  assert_contains "$out" "0.2155"                                        # Lattice resource
  d7 "$D7/cost.sh" 9 10
  assert_contains "$out" "1.4600"                                        # 0.14 x 9 + 0.02 x 10
}
# every row, hourly and total, for 1 h and 1 GB (a wrong rate in any row fails here)
test_d7_cost_every_row_is_pinned() {
  d7 "$D7/cost.sh" 1 1
  local row
  row() { printf '%s\n' "$out" | /usr/bin/grep "^$1" | tr -s ' '; }
  assert_contains "$(row 'peering')" "peering 0.0000 check 1 0.0000+"
  assert_contains "$(row 'transit gateway')" "transit gateway 0.1400 0.02 1 0.1600 "
  assert_contains "$(row 'tgw + 1:1 NAT')" "0.1400+ 0.02 1 0.1600+"
  assert_contains "$(row 'privatelink A to B')" "0.0512 0.01 1 0.0612 "
  assert_contains "$(row 'privatelink B to A')" "0.0512 0.01 1 0.0612 "
  assert_contains "$(row 'privatelink both ways')" "0.1024 0.01 1 0.1124 "
  assert_contains "$(row 'lattice resource')" "0.0685+ 0.01 1 0.0785+"
  assert_contains "$(row 'lattice service')" "0.0325 check 1 0.0325+"
}
test_d7_cost_refuses_bad_numbers() {
  local a
  for a in 0 abc -1 08 1001 '1 2' 1.5 ''; do
    d7 "$D7/cost.sh" "$a"; assert_status "$rc" 2 "arg '$a': $out"
  done
  d7 "$D7/cost.sh" 1 2 3; assert_status "$rc" 2
}
test_d7_cost_says_check_for_unknown_rates() {
  d7 "$D7/cost.sh" 1 1
  assert_contains "$out" "check"
  assert_contains "$(printf '%s\n' "$out" | /usr/bin/grep '^peering')" "check"
}
test_d7_sg_shows_ipv6_prefix_list_and_group_sources() {
  d7_setup; d7_strict; d7_sg_fixtures
  d7 "$D7/ladder.sh" sg
  assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_LOG")" "CidrIpv6,PrefixListId,ReferencedGroupInfo.GroupId"
  assert_contains "$(cat "$STUB_LOG.ctx")" "A|ap-southeast-1|ec2 describe-network-acls"
  assert_contains "$(cat "$STUB_LOG.ctx")" "B|ap-southeast-1|ec2 describe-network-acls"
  assert_contains "$(cat "$STUB_LOG")" "IsEgress==\`false\`"
  # NACL: both directions with ports, on A's public (task) and private subnets and on B's subnets
  assert_contains "$(cat "$STUB_LOG")" "Values=subnet-pub1,subnet-pub2,subnet-a1,subnet-a2"
  assert_contains "$(cat "$STUB_LOG")" "NetworkAcls[].Entries[].[Egress,RuleNumber,RuleAction,Protocol,CidrBlock,PortRange.From,PortRange.To]"
  assert_not_contains "$(/usr/bin/grep describe-network-acls "$STUB_LOG")" "=="
  assert_contains "$out" "True"; assert_contains "$out" "False"; assert_contains "$out" "65535"
}
test_d7_the_strict_stub_rejects_a_renamed_query_field() {
  d7_setup; d7_strict
  out=$(aws --profile lab-a ec2 describe-network-acls --query 'NetworkAcls[].Entries[].[RuleNum]' 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "not a field"
  out=$(aws --profile lab-a ec2 describe-route-tables --route-table-ids rtb-p1 --query 'RouteTables[0].Routes[].[Stat]' 2>&1) && rc=0 || rc=$?
  assert_nonzero "$rc"; assert_contains "$out" "not a field"
}
# routes of the transit gateway route table: both VPC ranges must be there and active
test_d7_conn_tgw_a_vpc_range_missing_from_the_gateway_routes_exits_3() {
  d7_setup; d7_strict; d7_tgw_fixtures
  cat > "$SB/tfout/xacct.json" <<'JSON'
{"connection_type":{"value":"tgw"},"connection_id":{"value":"tgw-1"}}
JSON
  printf '10.60.0.0/16\tpropagated\tactive\ttgw-attach-a' > "$SB/resp/A.any.ec2.search-transit-gateway-routes"
  d7 "$D7/ladder.sh" conn
  assert_status "$rc" 3 "$out"; assert_contains "$out" "NOT PROPAGATED or not active: 10.61.0.0/16"
  printf '10.60.0.0/16\tpropagated\tactive\ttgw-attach-a\n10.61.0.0/16\tpropagated\tblackhole\ttgw-attach-b' > "$SB/resp/A.any.ec2.search-transit-gateway-routes"
  d7 "$D7/ladder.sh" conn
  assert_status "$rc" 3 "$out"; assert_contains "$out" "10.61.0.0/16"
  : > "$SB/resp/A.any.ec2.search-transit-gateway-routes"
  d7 "$D7/ladder.sh" conn
  assert_status "$rc" 1 "$out"; assert_contains "$out" "COULD NOT READ"
  d7_tgw_fixtures
  d7 "$D7/ladder.sh" conn
  assert_status "$rc" 0 "$out"
  assert_contains "$(cat "$STUB_LOG")" "search-transit-gateway-routes --transit-gateway-route-table-id tgw-rtb-1"
}
test_d7_sg_empty_nacl_answer_is_a_failure_to_check() {
  d7_setup; d7_strict; d7_sg_fixtures; : > "$SB/resp/B.any.ec2.describe-network-acls"
  d7 "$D7/ladder.sh" sg
  assert_status "$rc" 1 "$out"; assert_contains "$out" "COULD NOT READ"
}
test_d7_dns_none_zone_means_no_zone() {
  d7_setup
  printf 'None' > "$SB/resp/any.any.route53.list-hosted-zones-by-name"
  d7 "$D7/ladder.sh" dns
  assert_status "$rc" 0 "$out"; assert_contains "$out" "no zone"
  assert_not_contains "$(cat "$STUB_LOG.sv")" "list-resource-record-sets"
}

# every terraform output read of every rung may fail on its own: the rung must then exit non-zero (kills a dropped `|| exit 1`)
test_d7_every_failing_output_read_fails_its_rung() {
  d7_setup; d7_strict; d7_rt_all_good; d7_sg_fixtures; d7_tgw_fixtures
  printf 'pcx-1\tactive\t10.60.0.0/16\t10.61.0.0/16\t555555555555' > "$SB/resp/any.any.ec2.describe-vpc-peering-connections"
  printf 'sg-task\tvpc-b\tpcx-1\tNone' > "$SB/resp/any.any.ec2.describe-security-group-references"
  mv "$SB/bin/terraform" "$SB/bin/terraform.inner"; : > "$SB/tcount"
  cat > "$SB/bin/terraform" <<'WRAP'
#!/bin/bash
d=$(dirname "$0")/..
case "$*" in *"output -json"*) n=$(cat "$d/tcount"); n=$((n+1)); echo "$n" > "$d/tcount"
  if [ "$n" = "$(cat "$d/tfailn" 2>/dev/null)" ]; then echo "injected terraform failure $n" >&2; exit 1; fi ;; esac
exec "$(dirname "$0")/terraform.inner" "$@"
WRAP
  chmod +x "$SB/bin/terraform"
  local c n i calls=0
  for c in outputs conn az routes sg refs; do
    echo 0 > "$SB/tfailn"; : > "$SB/tcount"; d7 "$D7/ladder.sh" $c
    assert_status "$rc" 0 "baseline $c: $out"
    n=$(cat "$SB/tcount")
    [ "$n" -gt 0 ] || fail "$c read no terraform output"
    i=1
    while [ $i -le $n ]; do
      echo $i > "$SB/tfailn"; : > "$SB/tcount"; d7 "$D7/ladder.sh" $c
      [ "$rc" -eq 1 ] || fail "$c: output read $i of $n failed and the rung exited $rc, wanted 1: $out"
      i=$((i+1)); calls=$((calls+1))
    done
  done
  [ "$calls" -gt 20 ] || fail "only $calls injected failures"
}
