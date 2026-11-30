# Tests for labs/capstone/check.sh and the capstone files (Task 16). Sourced by run.sh; every test runs in a
# sandbox with the stub aws and terraform and a private curl. No real AWS, no network.
C9=$LABS_DIR/capstone

c9_curl_stub() { # a curl that answers from files in $STUB_CURLD, keyed by URL; no file = DNS failure
  cat > "$SB/bin/curl" <<'STUB'
#!/bin/bash
echo "curl $*" >> "${STUB_LOG:-/dev/null}.curl"
out=; wflag=; url=
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift 2 ;;
    -w) wflag=$2; shift 2 ;;
    --noproxy|--connect-timeout|--max-time) shift 2 ;;
    -*) shift ;;
    *) url=$1; shift ;;
  esac
done
case "$url" in
  *:8080/call/team*) key=call ;;
  */call/partner*) key=atob ;;
  *script*) key=xss ;;
  *cloudfront.net*) key=front ;;
  *elb.amazonaws.com*) key=alb ;;
  *) key=other ;;
esac
f=$STUB_CURLD/$key
if [ ! -f "$f" ]; then echo "curl: (6) Could not resolve host" >&2; [ -z "$wflag" ] || printf '000'; exit 6; fi
rc=$(sed -n 1p "$f" | awk '{print $1}'); code=$(sed -n 1p "$f" | awk '{print $2}')
[ -z "$out" ] || sed 1d "$f" > "$out"
[ -z "$wflag" ] || printf '%s' "$code"
[ "$rc" = 0 ] || echo "curl: ($rc) stub failure" >&2
exit "$rc"
STUB
  chmod +x "$SB/bin/curl"
}
c9_curl() { printf '%s %s\n' "$2" "$3" > "$STUB_CURLD/$1"; [ $# -lt 4 ] || printf '%s\n' "$4" >> "$STUB_CURLD/$1"; }
c9_layer() { # c9_layer LAYER name=value ... : outputs.tf declaring every name, state JSON holding every name with a value
  local l=$1 kv n; shift
  mkdir -p "$SB/work/$l"; : > "$SB/work/$l/outputs.tf"
  for kv in "$@"; do n=${kv%%=*}; printf 'output "%s" { value = 1 }\n' "$n" >> "$SB/work/$l/outputs.tf"; done
  printf '%s\n' "$@" | jq -Rn '[inputs | select(contains("=")) | {(split("=")[0]): {value: (split("=")[1:] | join("="))}}] | add // {}' > "$SB/tfout/$l.json"
}
c9_decl() { printf 'output "%s" { value = 1 }\n' "$2" >> "$SB/work/$1/outputs.tf"; }  # declared, no value in state
c9_aws_wrapper() { # answers are keyed by id: a call that names another id than the stack's outputs gets ResourceNotFound
  [ -e "$SB/bin/aws.real" ] || mv "$SB/bin/aws" "$SB/bin/aws.real"
  rm -rf "$SB/resp/expect" "$SB/resp/byid" "$SB/resp/nth" "$SB/resp/cnt"
  cat > "$SB/bin/aws" <<'WRAP'
#!/bin/bash
# $STUB_RESP/expect/SVC.VERB holds lines "OPTION VALUE". A call to SVC VERB must carry at least one listed option, and for each
# listed option it carries the value must be one of the listed values. $STUB_RESP/byid/KEY answers any call that carries
# a value whose sanitized form is KEY (a second answer for another id).
args=("$@"); n=$#
for ex in "$STUB_RESP"/expect/*; do
  [ -f "$ex" ] || continue
  name=$(basename "$ex"); svc=${name%%.*}; verb=${name#*.}
  i=0; hit=0
  while [ $i -lt $((n-1)) ]; do [ "${args[$i]}" = "$svc" ] && [ "${args[$((i+1))]}" = "$verb" ] && hit=1; i=$((i+1)); done
  [ $hit = 1 ] || continue
  used=0
  for opt in $(awk '{print $1}' "$ex" | sort -u); do
    i=0
    while [ $i -lt $n ]; do
      if [ "${args[$i]}" = "$opt" ]; then
        used=1; v=${args[$((i+1))]}
        if ! awk -v o="$opt" -v v="$v" '$1 == o { sub(/^[^ ]+ /, ""); if ($0 == v) f = 1 } END { exit !f }' "$ex"; then
          echo "$svc $verb $opt $v" >> "$STUB_LOG.badid"
          echo "An error occurred (ResourceNotFound) when calling the $verb operation: $opt $v is not one of this stack's ids" >&2
          exit 254
        fi
      fi
      i=$((i+1))
    done
  done
  if [ $used = 0 ]; then echo "$svc $verb without a scoped option" >> "$STUB_LOG.badid"; echo "An error occurred (ResourceNotFound): $svc $verb was not scoped to an id" >&2; exit 254; fi
done
for nf in "$STUB_RESP"/nth/*; do
  [ -f "$nf" ] || continue
  name=$(basename "$nf"); svc=${name%%.*}; verb=${name#*.}; i=0; hit=0
  while [ $i -lt $((n-1)) ]; do [ "${args[$i]}" = "$svc" ] && [ "${args[$((i+1))]}" = "$verb" ] && hit=1; i=$((i+1)); done
  [ $hit = 1 ] || continue
  mkdir -p "$STUB_RESP/cnt"; c=$(cat "$STUB_RESP/cnt/$name" 2>/dev/null || echo 0); c=$((c+1)); echo "$c" > "$STUB_RESP/cnt/$name"
  if [ "$c" = "$(cat "$nf")" ]; then echo "An error occurred (Throttling) when calling the $verb operation: rate exceeded" >&2; exit 254; fi
done
for a in "$@"; do
  k=$(printf '%s' "$a" | tr -c 'A-Za-z0-9.=,-' '_')
  if [ -f "$STUB_RESP/byid/$k" ]; then echo "aws $*" >> "$STUB_LOG"; cat "$STUB_RESP/byid/$k"; echo; exit 0; fi
done
exec "$C9_REAL" "$@"
WRAP
  chmod +x "$SB/bin/aws"; export C9_REAL="$SB/bin/aws.real"
}
c9_expect() { mkdir -p "$SB/resp/expect"; printf '%s\n' "${@:2}" > "$SB/resp/expect/$1"; }   # c9_expect SVC.VERB 'OPTION VALUE' ...
c9_byid() { mkdir -p "$SB/resp/byid"; printf '%s' "$2" > "$SB/resp/byid/$(printf '%s' "$1" | tr -c 'A-Za-z0-9.=,-' '_')"; }   # c9_byid VALUE JSON
c9_dist() { # c9_dist STATUS WEBACLID ORIGINSJSON [DOMAIN] [COMMENT] [ORDEREDITEMSJSON]
  printf '{"Distribution":{"Status":"%s","DomainName":"%s","DistributionConfig":{"Comment":"%s","WebACLId":"%s","DefaultCacheBehavior":{"CachePolicyId":"cp"},"CacheBehaviors":{"Items":%s},"Origins":{"Items":%s}}}}' "$1" "${4:-d111.cloudfront.net}" "${5:-opslab-edge}" "$2" "${6:-[]}" "$3" > "$SB/resp/any.any.cloudfront.get-distribution"
}
c9_policies() { # c9_policies ID:MIN:DEFAULT ... (DEFAULT "none" leaves DefaultTTL out of the answer)
  local items= t id mn df cfg
  for t in "$@"; do id=${t%%:*}; mn=${t#*:}; df=${mn#*:}; mn=${mn%%:*}
    cfg="\"MinTTL\":$mn,\"MaxTTL\":31536000"; [ "$df" = none ] || cfg="$cfg,\"DefaultTTL\":$df"
    items="$items${items:+,}{\"Type\":\"custom\",\"CachePolicy\":{\"Id\":\"$id\",\"CachePolicyConfig\":{$cfg}}}"
  done
  echo "{\"CachePolicyList\":{\"Items\":[$items]}}" > "$SB/resp/any.any.cloudfront.list-cache-policies"
}
c9_policy() { echo "{\"CachePolicyList\":{\"Items\":[{\"Type\":\"custom\",\"CachePolicy\":{\"Id\":\"cp\",\"CachePolicyConfig\":{\"MinTTL\":$1,\"DefaultTTL\":$2,\"MaxTTL\":31536000}}}]}}" > "$SB/resp/any.any.cloudfront.list-cache-policies"; }   # c9_policy MINTTL DEFAULTTTL
C9_ACL=arn:aws:wafv2:us-east-1:444444444444:global/webacl/n/id
C9_VO='[{"VpcOriginConfig":{"VpcOriginId":"vo-1"}}]'
c9_setup() {
  write_env DOMAIN_NAME=
  export LAYERS_DIR="$SB/work" STUB_RESP="$SB/resp" STUB_TF_OUT="$SB/tfout" STUB_CURLD="$SB/curld" LAB_CAPSTONE_DIR="$SB/cap"
  mkdir -p "$SB/work" "$SB/resp" "$SB/tfout" "$SB/curld" "$SB/cap/partner"
  c9_curl_stub; c9_aws_wrapper
  c9_layer base vpc_a_id=vpc-a vpc_a_cidr=10.60.0.0/16 public_subnet_ids=x private_subnet_ids=x rt_public_a_id=rtb-1 rt_private_a_ids=x ecr_repo_url=r diag_role_arn_a=arn vpc_b_id=vpc-b vpc_b_cidr=10.61.0.0/16 subnets_b=x rt_b_id=rtb-b vpc_overlap_id=vpc-o subnets_overlap=x diag_role_arn_b=arn
  c9_layer service alb_arn=arn:alb alb_dns_name=internal-opslab.ap-southeast-1.elb.amazonaws.com alb_sg_id=sg-alb listener_arn=arn:listener prod_rule_arn=arn:rule tg_blue_arn=arn:tg cluster_name=opslab service_name=opslab-app task_family=f task_sg_id=sg-t app_log_group=/g alb_logs_bucket=b scalable_resource_id=service/opslab/opslab-app partner_cluster=opslab-b-partner partner_service=opslab-b-partner partner_sg_id=sg-p
  c9_decl service tg_green_arn; c9_decl service test_rule_arn
  c9_layer edge distribution_id=E1 distribution_domain=d111.cloudfront.net web_acl_arn=$C9_ACL web_acl_name=n web_acl_id=id vpc_origin_id=vo-1
  c9_decl edge cert_arn_use1; c9_decl edge cert_arn_regional
  c9_layer xacct connection_type=peering connection_id=pcx-1 a_to_b_url=http://partner.opslab.internal b_to_a_url=http://team.opslab.internal
  echo '{"partner_nlb_sg_id":{"value":"sg-nlb"},"partner_nlb_arn":{"value":"arn:nlb"},"partner_sg_id":{"value":"sg-p"}}' > "$SB/tfout/partner.json"
  local R=$SB/resp
  echo '{"Rules":[{"RuleArn":"arn:rule","Actions":[{"Type":"forward","ForwardConfig":{"TargetGroups":[{"TargetGroupArn":"arn:tg","Weight":100}]}}]}]}' > "$R/any.any.elbv2.describe-rules"
  echo '{"LoadBalancers":[{"LoadBalancerArn":"arn:alb","DNSName":"internal-opslab.ap-southeast-1.elb.amazonaws.com","Scheme":"internal","Type":"application","SecurityGroups":["sg-alb"]}]}' > "$R/any.any.elbv2.describe-load-balancers"
  echo '{"Listeners":[{"LoadBalancerArn":"arn:alb","Port":80,"Protocol":"HTTP"}]}' > "$R/any.any.elbv2.describe-listeners"
  echo '{"TargetHealthDescriptions":[{"TargetHealth":{"State":"healthy"}},{"TargetHealth":{"State":"healthy"}}]}' > "$R/any.any.elbv2.describe-target-health"
  echo '{"services":[{"status":"ACTIVE","desiredCount":2,"runningCount":2,"taskDefinition":"arn:td"}],"failures":[]}' > "$R/any.any.ecs.describe-services"
  echo '{"taskDefinition":{"containerDefinitions":[{"name":"app"}]}}' > "$R/any.any.ecs.describe-task-definition"
  echo '{"ScalableTargets":[{"MinCapacity":2,"MaxCapacity":6}]}' > "$R/any.any.application-autoscaling.describe-scalable-targets"
  echo '{"ScalingPolicies":[{"PolicyName":"p"}]}' > "$R/any.any.application-autoscaling.describe-scaling-policies"
  echo '{"SecurityGroupRules":[{"IsEgress":false,"PrefixListId":"pl-1","FromPort":80}]}' > "$R/any.any.ec2.describe-security-group-rules"
  c9_byid "Name=group-id,Values=sg-t" '{"SecurityGroupRules":[{"IsEgress":false,"FromPort":8080,"ToPort":8080,"ReferencedGroupInfo":{"GroupId":"sg-alb"}}]}'
  c9_byid "Name=group-id,Values=sg-nlb" '{"SecurityGroupRules":[{"IsEgress":false,"FromPort":80,"ToPort":80,"CidrIpv4":"10.60.0.0/16"}]}'
  c9_dist Deployed "$C9_ACL" "$C9_VO"
  echo '{"VpcOrigin":{"VpcOriginEndpointConfig":{"Arn":"arn:alb"}}}' > "$R/any.any.cloudfront.get-vpc-origin"
  c9_policy 0 0
  echo "{\"WebACL\":{\"ARN\":\"$C9_ACL\",\"Rules\":[{\"Name\":\"r\"}]}}" > "$R/any.any.wafv2.get-web-acl"
  echo '{"RouteTables":[{"Routes":[{"DestinationCidrBlock":"10.60.0.0/16","VpcPeeringConnectionId":"pcx-1"}]}]}' > "$R/any.any.ec2.describe-route-tables"
  echo '{"taskArns":["arn:task"]}' > "$R/B.any.ecs.list-tasks"
  echo '{"NetworkInterfaces":[{"Association":{"PublicIp":"198.51.100.9"}}]}' > "$R/any.any.ec2.describe-network-interfaces"
  c9_expect elbv2.describe-load-balancers '--load-balancer-arns arn:alb'
  c9_expect elbv2.describe-listeners '--listener-arns arn:listener'
  c9_expect elbv2.describe-rules '--rule-arns arn:rule' '--listener-arn arn:listener'
  c9_expect elbv2.describe-target-health '--target-group-arn arn:tg'
  c9_expect ecs.describe-services '--cluster opslab' '--services opslab-app'
  c9_expect ecs.describe-task-definition '--task-definition arn:td'
  c9_expect application-autoscaling.describe-scalable-targets '--resource-ids service/opslab/opslab-app'
  c9_expect application-autoscaling.describe-scaling-policies '--resource-id service/opslab/opslab-app'
  c9_expect ec2.describe-security-group-rules '--filters Name=group-id,Values=sg-alb' '--filters Name=group-id,Values=sg-t' '--filters Name=group-id,Values=sg-nlb'
  c9_expect cloudfront.get-distribution '--id E1'
  c9_expect cloudfront.get-vpc-origin '--id vo-1'
  c9_expect wafv2.get-web-acl '--name n' '--id id'
  c9_expect ec2.describe-route-tables '--route-table-ids rtb-b'
  c9_expect ecs.list-tasks '--cluster opslab-b-partner' '--service-name opslab-b-partner'
  c9_expect ecs.describe-tasks '--cluster opslab-b-partner' '--tasks arn:task'
  c9_expect ec2.describe-network-interfaces '--network-interface-ids eni-0stub'
  c9_curl alb 28 000
  c9_curl front 0 200
  c9_curl xss 0 403
  c9_curl call 0 200 '{"target":"team","upstream_status":200,"elapsed_ms":4}'
  c9_curl atob 0 200 '{"target":"partner","upstream_status":200,"elapsed_ms":9}'
}
c9() { out=$(/bin/bash "$C9/check.sh" "$@" 2>&1 < /dev/null) && rc=0 || rc=$?; }
c9_has() { printf '%s\n' "$out" | /usr/bin/grep -qF -- "$1" || fail "output lacks '$1'. Got: $out"; }
c9_line() { printf '%s\n' "$out" | /usr/bin/grep -F -- "$1" | sed -n 1p; }

test_c9_good_stack_passes_with_exit_0() {
  c9_setup; c9
  assert_status "$rc" 0 "$out"; c9_has "RESULT: PASS (exit 0)"
  assert_not_contains "$out" "FAIL "; assert_not_contains "$out" "COULD NOT CHECK "
  assert_no_mutating
}
test_c9_usage_and_help() {
  c9_setup; c9 extra; assert_status "$rc" 2
  c9 -h; assert_status "$rc" 0; c9_has "usage: check.sh"
  [ ! -s "$STUB_LOG" ] || fail "an aws call happened for usage"
}
test_c9_guard_first_wrong_account_makes_no_other_call() {
  c9_setup; export STUB_ACCOUNT=999999999999
  c9; assert_nonzero "$rc"; c9_has "999999999999"
  [ "$(sort -u "$STUB_LOG.sv" | tr '\n' ';')" = "sts get-caller-identity;" ] || fail "calls before the guard: $(sort -u "$STUB_LOG.sv" | tr '\n' ';')"
  [ ! -s "$STUB_LOG.curl" ] || fail "curl ran before the guard"
}
test_c9_guard_wrong_account_b() {
  c9_setup; export STUB_ACCOUNT_B=999999999999
  c9; assert_nonzero "$rc"; c9_has "999999999999"; assert_not_contains "$(cat "$STUB_LOG.sv")" "elbv2"
}
c9_missing_loop() { # c9_missing_loop LAYER:NAME ... : each output block removed gets its own single message
  c9_setup
  local ln l n f bak
  for ln in "$@"; do
    l=${ln%%:*}; n=${ln#*:}; f=$SB/work/$l/outputs.tf; bak=$f.bak
    cp "$f" "$bak"; /usr/bin/grep -v "output \"$n\" " "$bak" > "$f"
    c9
    assert_status "$rc" 1 "($l.$n missing) $out"
    c9_has "FAIL            output $l.$n: no output \"$n\" block"
    [ "$(printf '%s\n' "$out" | /usr/bin/grep -c 'no output "')" = 1 ] || fail "$l.$n: more than its own message: $out"
    cp "$bak" "$f"
  done
}
test_c9_every_missing_output_block_has_its_own_message_base() {
  c9_missing_loop base:vpc_a_id base:vpc_a_cidr base:public_subnet_ids base:private_subnet_ids base:rt_public_a_id base:rt_private_a_ids base:ecr_repo_url base:diag_role_arn_a \
    base:vpc_b_id base:vpc_b_cidr base:subnets_b base:rt_b_id base:vpc_overlap_id base:subnets_overlap base:diag_role_arn_b
}
test_c9_every_missing_output_block_has_its_own_message_service() {
  c9_missing_loop service:alb_arn service:alb_dns_name service:alb_sg_id service:listener_arn service:prod_rule_arn service:test_rule_arn service:tg_blue_arn service:tg_green_arn \
    service:cluster_name service:service_name service:task_family service:task_sg_id service:app_log_group service:alb_logs_bucket service:scalable_resource_id \
    service:partner_cluster service:partner_service service:partner_sg_id
}
test_c9_every_missing_output_block_has_its_own_message_edge_xacct() {
  c9_missing_loop edge:distribution_id edge:distribution_domain edge:web_acl_arn edge:web_acl_name edge:web_acl_id edge:vpc_origin_id edge:cert_arn_use1 edge:cert_arn_regional \
    xacct:connection_type xacct:connection_id xacct:a_to_b_url xacct:b_to_a_url
}
c9_null_loop() { # c9_null_loop LAYER:NAME ... : each output omitted from state (null) fails alone (the null case)
  c9_setup
  local ln l n f bak
  for ln in "$@"; do
    l=${ln%%:*}; n=${ln#*:}; f=$SB/tfout/$l.json; bak=$f.bak
    cp "$f" "$bak"; jq --arg n "$n" 'del(.[$n])' "$bak" > "$f"
    c9
    assert_status "$rc" 1 "($l.$n null) $out"
    c9_has "FAIL            output $l.$n: declared but null, empty or absent"
    cp "$bak" "$f"
  done
}
test_c9_every_required_output_null_fails_alone_base() {
  c9_null_loop base:vpc_a_id base:vpc_a_cidr base:public_subnet_ids base:private_subnet_ids base:rt_public_a_id base:rt_private_a_ids base:ecr_repo_url base:diag_role_arn_a \
    base:vpc_b_id base:vpc_b_cidr base:subnets_b base:rt_b_id base:vpc_overlap_id base:subnets_overlap base:diag_role_arn_b
}
test_c9_every_required_output_null_fails_alone_service() {
  c9_null_loop service:alb_arn service:alb_dns_name service:alb_sg_id service:listener_arn service:prod_rule_arn service:tg_blue_arn \
    service:cluster_name service:service_name service:task_family service:task_sg_id service:app_log_group service:alb_logs_bucket service:scalable_resource_id \
    service:partner_cluster service:partner_service service:partner_sg_id
}
test_c9_every_required_output_null_fails_alone_edge_xacct() {
  c9_null_loop edge:distribution_id edge:distribution_domain edge:web_acl_arn edge:web_acl_name edge:web_acl_id edge:vpc_origin_id \
    xacct:connection_type xacct:connection_id xacct:a_to_b_url xacct:b_to_a_url
}
test_c9_nullable_outputs_may_be_null() {
  c9_setup; c9; assert_status "$rc" 0 "$out"
  c9_has "PASS            output service.tg_green_arn (declared; null is allowed)"
  c9_has "PASS            output edge.cert_arn_regional (declared; null is allowed)"
}
test_c9_empty_string_output_fails() {
  c9_setup; jq '.alb_arn.value = ""' "$SB/tfout/service.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/service.json"
  c9; assert_status "$rc" 1; c9_has "FAIL            output service.alb_arn: declared but null, empty"
}
test_c9_missing_layer_directory_fails_each_output() {
  c9_setup; rm -rf "$SB/work/edge"; c9
  assert_status "$rc" 1; c9_has "FAIL            output edge.web_acl_arn: the directory"
}
test_c9_terraform_output_failure_is_could_not_check() {
  c9_setup; echo 'not json' > "$SB/tfout/service.json"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK output service.alb_arn"; assert_not_contains "$out" "RESULT: PASS"
}
test_c9_connection_type_must_be_allowed() {
  c9_setup; jq '.connection_type.value = "lattice"' "$SB/tfout/xacct.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/xacct.json"
  c9; assert_status "$rc" 1; c9_has "FAIL            connection type: 'lattice'"
}
test_c9_no_registered_target_fails() {
  c9_setup; echo '{"TargetHealthDescriptions":[]}' > "$SB/resp/any.any.elbv2.describe-target-health"; c9
  assert_status "$rc" 1; c9_has "FAIL            healthy targets: no target is registered"
}
test_c9_one_healthy_target_fails() {
  c9_setup; echo '{"TargetHealthDescriptions":[{"TargetHealth":{"State":"healthy"}}]}' > "$SB/resp/any.any.elbv2.describe-target-health"; c9
  assert_status "$rc" 1; c9_has "FAIL            healthy targets: 1 healthy of 1"
}
test_c9_unhealthy_target_fails_with_states() {
  c9_setup; echo '{"TargetHealthDescriptions":[{"TargetHealth":{"State":"healthy"}},{"TargetHealth":{"State":"healthy"}},{"TargetHealth":{"State":"unhealthy"}}]}' > "$SB/resp/any.any.elbv2.describe-target-health"; c9
  assert_status "$rc" 1; c9_has "2 healthy of 3 (states: healthy,healthy,unhealthy)"
}
test_c9_rule_without_forward_fails() {
  c9_setup; echo '{"Rules":[{"Actions":[{"Type":"fixed-response"}]}]}' > "$SB/resp/any.any.elbv2.describe-rules"; c9
  assert_status "$rc" 1; c9_has "forwards to no target group"
}
test_c9_empty_or_error_answers_are_could_not_check() {
  c9_setup; : > "$SB/resp/any.any.elbv2.describe-target-health"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK healthy targets: describe-target-health: the answer was empty"
  c9_setup; echo 'ERR:An error occurred (AccessDenied) when calling the DescribeTargetHealth operation' > "$SB/resp/any.any.elbv2.describe-target-health"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK healthy targets: describe-target-health: the call failed"
  c9_setup; echo '{"TargetHealthDescriptions":[],"NextMarker":"m"}' > "$SB/resp/any.any.elbv2.describe-target-health"; c9
  assert_status "$rc" 3 "$out"; c9_has "continuation token"
  c9_setup; echo '{"Other":1}' > "$SB/resp/any.any.elbv2.describe-target-health"; c9
  assert_status "$rc" 3 "$out"; c9_has "no TargetHealthDescriptions array"
}
test_c9_ecs_service_not_steady() {
  c9_setup; echo '{"services":[{"status":"ACTIVE","desiredCount":2,"runningCount":1}],"failures":[]}' > "$SB/resp/any.any.ecs.describe-services"; c9
  assert_status "$rc" 1; c9_has "FAIL            ECS service steady: desired 2 but running 1"
  echo '{"services":[],"failures":[{"reason":"MISSING"}]}' > "$SB/resp/any.any.ecs.describe-services"; c9
  assert_status "$rc" 1; c9_has "did not return exactly the one service"
}
test_c9_scaling_failures_each_own_message() {
  c9_setup; echo '{"ScalableTargets":[]}' > "$SB/resp/any.any.application-autoscaling.describe-scalable-targets"; c9
  assert_status "$rc" 1; c9_has "FAIL            scaling target: no scalable target registered"
  echo '{"ScalableTargets":[{"MinCapacity":2,"MaxCapacity":2}]}' > "$SB/resp/any.any.application-autoscaling.describe-scalable-targets"; c9
  assert_status "$rc" 1; c9_has "min 2, max 2"
  echo '{"ScalableTargets":[{"MinCapacity":2,"MaxCapacity":6}]}' > "$SB/resp/any.any.application-autoscaling.describe-scalable-targets"
  echo '{"ScalingPolicies":[]}' > "$SB/resp/any.any.application-autoscaling.describe-scaling-policies"; c9
  assert_status "$rc" 1; c9_has "FAIL            scaling policy: the target exists"
  echo '{"ScalingPolicies":[{"PolicyName":"p"}],"NextToken":"t"}' > "$SB/resp/any.any.application-autoscaling.describe-scaling-policies"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK scaling policy"
  : > "$SB/resp/any.any.application-autoscaling.describe-scaling-policies"; c9
  assert_status "$rc" 3 "$out"; c9_has "the answer was empty"
}
test_c9_scaling_resource_id_must_match_the_service() {
  c9_setup; jq '.scalable_resource_id.value = "service/other/opslab-app"' "$SB/tfout/service.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/service.json"; c9
  assert_status "$rc" 1; c9_has "FAIL            scaling target: scalable_resource_id is 'service/other/opslab-app'"
}
test_c9_direct_alb_answer_of_any_class_fails() {
  local code
  for code in 200 301 403 404 502; do
    c9_setup; c9_curl alb 0 "$code"; c9
    assert_status "$rc" 1 "code $code: $out"; c9_has "FAIL            direct ALB access refused: the ALB answered HTTP $code"
  done
}
test_c9_direct_alb_timeout_passes_refusal_is_not_a_pass() {
  c9_setup; c9_curl alb 28 000; c9; assert_status "$rc" 0 "$out"; c9_has "the connection timed out"
  c9_curl alb 7 000; c9; assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK direct ALB access refused: connection refused (curl exit 7)"
}
test_c9_direct_alb_dns_or_tool_failure_is_not_a_pass() {
  c9_setup; rm -f "$SB/curld/alb"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK direct ALB access refused: could not resolve"
  c9_curl alb 35 000; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK direct ALB access refused: curl exit 35"
  c9_curl alb 56 000; c9
  assert_status "$rc" 1 "$out"; c9_has "a connection to the ALB was made"
}
test_c9_alb_security_group_open_to_world_fails() {
  c9_setup; echo '{"SecurityGroupRules":[{"IsEgress":false,"CidrIpv4":"0.0.0.0/0","FromPort":80}]}' > "$SB/resp/any.any.ec2.describe-security-group-rules"; c9
  assert_status "$rc" 1; c9_has "FAIL            ALB security group not open to the world: sg-alb has 1 ingress"
  echo '{"SecurityGroupRules":[]}' > "$SB/resp/any.any.ec2.describe-security-group-rules"; c9
  assert_status "$rc" 3 "$out"; c9_has "no rules returned"
}
test_c9_front_door_failures() {
  c9_setup; c9_curl front 0 503; c9
  assert_status "$rc" 1; c9_has "FAIL            front door answers /healthz: HTTP 503"
  rm -f "$SB/curld/front"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK front door answers /healthz"
  c9_setup; c9_dist InProgress "$C9_ACL" "$C9_VO"; c9
  assert_status "$rc" 1; c9_has "FAIL            distribution deployed: status is InProgress"
}
test_c9_vpc_origin_must_be_used() {
  c9_setup; c9_dist Deployed "$C9_ACL" '[{"DomainName":"alb.example"}]'; c9
  assert_status "$rc" 1; c9_has "FAIL            VPC origin used: no origin of the distribution uses VPC origin vo-1"
}
test_c9_waf_not_attached_or_wrong_acl() {
  c9_setup; c9_dist Deployed "" "$C9_VO"; c9
  assert_status "$rc" 1; c9_has "FAIL            WAF attached: the distribution has no web ACL"
  c9_dist Deployed arn:other "$C9_VO"; c9
  assert_status "$rc" 1; c9_has "FAIL            WAF attached: the distribution's web ACL is 'arn:other'"
}
test_c9_waf_with_no_rules_fails() {
  c9_setup; echo "{\"WebACL\":{\"ARN\":\"$C9_ACL\",\"Rules\":[]}}" > "$SB/resp/any.any.wafv2.get-web-acl"; c9
  assert_status "$rc" 1; c9_has "FAIL            WAF rules: the web ACL has no rules"
}
test_c9_waf_must_block_the_test_request() {
  c9_setup; c9_curl xss 0 200; c9
  assert_status "$rc" 1; c9_has "FAIL            WAF blocks a test request: HTTP 200"
  c9_curl xss 0 403; c9_curl front 0 503; c9
  assert_status "$rc" 1; c9_has "403, but /healthz did not answer 200"
  c9_setup; rm -f "$SB/curld/xss"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK WAF blocks a test request"
}
test_c9_b_to_a_outcomes() {
  c9_setup; c9_curl call 0 200 '{"target":"team","upstream_status":503}'; c9
  assert_status "$rc" 1; c9_has "FAIL            B reaches A: the partner app reached team.opslab.internal but it answered 503"
  c9_curl call 0 502 '{"target":"team","error":"i/o timeout","elapsed_ms":5001}'; c9
  assert_status "$rc" 1; c9_has "could not call team.opslab.internal within 5 s: i/o timeout"
  echo '{"resources":[{"type":"aws_lb"}]}' > "$SB/cap/partner/terraform.tfstate"
  c9_curl call 28 000; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK B reaches A: could not reach the partner task from your machine"; c9_has "probe_cidrs"
  c9_curl call 0 404 '{"error":"unknown target"}'; c9
  assert_status "$rc" 3 "$out"; c9_has "does not know 'team'"
  c9_curl call 0 200 '{"target":"team"}'; c9
  assert_status "$rc" 3 "$out"; c9_has "no upstream_status"
}
test_c9_b_to_a_no_task_or_no_ip() {
  c9_setup; echo '{"taskArns":[]}' > "$SB/resp/B.any.ecs.list-tasks"; c9
  assert_status "$rc" 1; c9_has "FAIL            B reaches A: no RUNNING partner task"
  c9_setup; echo '{"NetworkInterfaces":[{}]}' > "$SB/resp/any.any.ec2.describe-network-interfaces"; c9
  assert_status "$rc" 3 "$out"; c9_has "no usable public IP"
}
test_c9_failure_beats_could_not_check() {
  c9_setup; c9_curl alb 0 200; c9_curl xss 0 200; rm -f "$SB/curld/front"; c9
  assert_status "$rc" 1 "$out"; c9_has "RESULT: FAIL"
}
test_c9_account_b_off_is_a_rehearsal_never_a_pass() {
  c9_setup; write_env DOMAIN_NAME= ENABLE_ACCOUNT_B=false
  for n in vpc_b_id vpc_b_cidr subnets_b rt_b_id vpc_overlap_id subnets_overlap diag_role_arn_b; do jq --arg n "$n" 'del(.[$n])' "$SB/tfout/base.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/base.json"; done
  for n in partner_cluster partner_service partner_sg_id; do jq --arg n "$n" 'del(.[$n])' "$SB/tfout/service.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/service.json"; done
  echo '{}' > "$SB/tfout/xacct.json"
  c9
  assert_status "$rc" 4 "$out"; c9_has "RESULT: REHEARSAL (exit 4)"; c9_has "SKIPPED         B reaches A: account B is off"
  assert_not_contains "$out" "RESULT: PASS"
  [ ! -s "$STUB_LOG.curl" ] || ! /usr/bin/grep -q ':8080' "$STUB_LOG.curl" || fail "probed a partner task with B off"
  assert_not_contains "$(cat "$STUB_LOG.ctx")" "B|"
}
test_c9_domain_set_is_refused_before_any_call() {
  c9_setup; write_env DOMAIN_NAME=lab.example.net
  c9; assert_nonzero "$rc"; c9_has "DOMAIN_NAME is set"
  [ ! -s "$STUB_LOG.sv" ] || fail "an aws call happened: $(cat "$STUB_LOG.sv")"
}
test_c9_only_read_calls_and_no_identity_override() {
  c9_setup; c9
  assert_no_mutating
  assert_not_contains "$(cat "$STUB_LOG")" "--profile lab-a --region ap-southeast-1 --profile"
}

# ---- partner root and files ----
test_c9_partner_root_files_and_provider_discipline() {
  local d=$C9/partner f n r
  for f in versions.tf variables.tf main.tf outputs.tf tests/contract.tftest.hcl; do [ -f "$d/$f" ] || fail "missing partner/$f"; done
  r=$(/usr/bin/grep -c '^resource "' "$d/main.tf"); n=$(/usr/bin/grep -c '^  provider  *= aws.partner' "$d/main.tf")
  [ "$r" -ge 1 ] && [ "$r" = "$n" ] || fail "$r resources but $n with provider = aws.partner"
  /usr/bin/grep -q 'providers = {' "$d/main.tf" || fail "module is not given the partner provider"
  [ "$(/usr/bin/grep -c -- '-b-' "$d/main.tf")" -ge 5 ] || fail "B names must contain -b-"
  for n in partner_cluster partner_service partner_sg_id partner_nlb_arn partner_nlb_dns_name partner_nlb_zone_id partner_nlb_sg_id; do
    /usr/bin/grep -q "^output \"$n\"" "$d/outputs.tf" || fail "partner output $n missing"
  done
  /usr/bin/grep -q 'source = "../../layers/service/modules/ecs_service"' "$d/main.tf" || fail "module path"
  [ -f "$LABS_DIR/layers/service/modules/ecs_service/main.tf" ] || fail "module is not where partner/main.tf points"
  if ls "$d"/*.tfvars "$d"/*.tfstate* >/dev/null 2>&1; then fail "tfvars or state shipped in partner/"; fi
}
test_c9_partner_layer_is_what_tf_and_down_expect() {
  [ "$(LAB_CAPSTONE_DIR= bash -c ". '$LABS_DIR/lib/common.sh'; . '$LABS_DIR/lib/days.sh'; layer_dir partner")" = "$LABS_DIR/capstone/partner" ] || fail "layer_dir partner"
}
test_c9_capstone_files_exist_and_use_only_placeholder_ids() {
  local f ids
  for f in "$LABS_DIR/../content/capstone.md" "$C9/README.md" "$C9/SOLUTION.md" "$C9/teardown.md" "$C9/RUBRIC.md" "$C9/check.sh" "$LABS_DIR/day09/README.md"; do
    [ -s "$f" ] || { fail "missing or empty $f"; continue; }
    ids=$(/usr/bin/grep -Eo '(^|[^0-9])[0-9]{12}([^0-9]|$)' "$f" | /usr/bin/grep -Eo '[0-9]{12}' | /usr/bin/grep -v -E '^(111111111111|222222222222)$' | sort -u | tr '\n' ' ')
    [ -z "$ids" ] || fail "$f has account-like ids: $ids"
  done
}
c9_pasted_block_comments() { # prints "file:line" of a # inside a sh/zsh/bash/console fence
  awk -v F="$1" '/^```(sh|zsh|bash)/ {inb=1; next} /^```/ {inb=0; next} inb && ($0 ~ /^[[:space:]]*#/ || $0 ~ /[[:space:]]#[[:space:]]/ ) {print F ":" NR}' "$1"
}
test_c9_no_hash_comments_in_pasted_blocks() {
  local f hits=
  for f in "$LABS_DIR/../content/capstone.md" "$C9/README.md" "$C9/teardown.md" "$C9/RUBRIC.md" "$LABS_DIR/day09/README.md" "$C9/SOLUTION.md"; do
    [ -f "$f" ] || continue
    hits="$hits$(c9_pasted_block_comments "$f")"
  done
  [ -z "$hits" ] || fail "# in a pasted block: $hits"
}
test_c9_solution_is_not_needed_during_the_capstone() {
  local f l
  for f in "$LABS_DIR/../content/capstone.md" "$C9/README.md" "$C9/teardown.md" "$C9/RUBRIC.md" "$LABS_DIR/day09/README.md"; do
    [ -f "$f" ] || continue
    while IFS= read -r l; do
      [ -n "$l" ] || continue
      case "$l" in *"after the capstone"*|*"After the capstone"*|*"not open"*|*"Do not open"*|*"never open"*|*"does not need"*) ;; *) fail "$f mentions SOLUTION without saying it is for after: $l" ;; esac
    done <<EOT
$(/usr/bin/grep -n 'SOLUTION' "$f" | /usr/bin/grep -v 'faults/SOLUTION' || true)
EOT
  done
}
test_c9_teardown_keeps_the_r40_order_and_names_both_accounts() {
  local f=$C9/teardown.md a b c d
  [ -f "$f" ] || { fail "no teardown.md"; return; }
  a=$(/usr/bin/grep -n 'tf.sh xacct destroy' "$f" | sed -n 1p | cut -d: -f1); b=$(/usr/bin/grep -n 'tf.sh partner destroy' "$f" | sed -n 1p | cut -d: -f1)
  c=$(/usr/bin/grep -n 'tf.sh edge destroy' "$f" | sed -n 1p | cut -d: -f1); d=$(/usr/bin/grep -n 'tf.sh service destroy' "$f" | sed -n 1p | cut -d: -f1)
  [ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ -n "$d" ] || { fail "missing a step: $a $b $c $d"; return; }
  [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && [ "$c" -lt "$d" ] || fail "order must be xacct, partner, edge, service: $a $b $c $d"
  /usr/bin/grep -q 'verify-teardown.sh' "$f" || fail "no verify-teardown step"
  /usr/bin/grep -q 'down.sh --all' "$f" || fail "no down.sh --all step"
  /usr/bin/grep -qi 'account B' "$f" || fail "does not name account B"
}
test_c9_no_persisted_toggle_files_are_taught() {
  local f
  for f in "$LABS_DIR/../content/capstone.md" "$C9/README.md" "$C9/teardown.md" "$LABS_DIR/day09/README.md"; do
    [ -f "$f" ] || continue
    ! /usr/bin/grep -q 'local.tfvars' "$f" || fail "$f tells the learner to use a local.tfvars file"
  done
}

# ---- identity: every output must name the resource the checks then read ----
test_c9_calls_carry_the_stacks_own_ids() {
  c9_setup; c9; assert_status "$rc" 0 "$out"
  local want
  for want in "get-distribution --id E1" "get-vpc-origin --id vo-1" "Name=group-id,Values=sg-alb" "Name=group-id,Values=sg-t" "Name=group-id,Values=sg-nlb" \
    "--target-group-arn arn:tg" "--resource-ids service/opslab/opslab-app" "--resource-id service/opslab/opslab-app" "--load-balancer-arns arn:alb" \
    "--listener-arns arn:listener" "--rule-arns arn:rule" "--listener-arn arn:listener" "--route-table-ids rtb-b" "get-web-acl"; do
    /usr/bin/grep -qF -- "$want" "$STUB_LOG" || fail "no call carried '$want'"
  done
  [ ! -s "$STUB_LOG.badid" ] || fail "a call named an id that is not the stack's: $(cat "$STUB_LOG.badid")"
}
test_c9_a_call_with_a_wrong_id_is_never_a_pass() {
  local ln l n v
  for ln in edge:distribution_id=E9 service:alb_arn=arn:other service:prod_rule_arn=arn:other service:listener_arn=arn:other service:alb_sg_id=sg-other \
    service:scalable_resource_id=service/x/y service:task_sg_id=sg-other edge:vpc_origin_id=vo-9 base:rt_b_id=rtb-x; do
    c9_setup; l=${ln%%:*}; n=${ln#*:}; v=${n#*=}; n=${n%%=*}
    jq --arg n "$n" --arg v "$v" '.[$n].value = $v' "$SB/tfout/$l.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/$l.json"
    c9
    [ "$rc" -ne 0 ] || fail "$l.$n=$v still passes: $out"
    [ "$rc" -ne 4 ] || fail "rc 4"
  done
}
test_c9_everything_foreign_fails_with_its_own_messages() {
  c9_setup
  # the outputs point at other resources than the ones the ids describe; the stub answers for the foreign ids too
  jq '.alb_dns_name.value = "internal-other.elb.amazonaws.com" | .prod_rule_arn.value = "arn:foreign-rule"' "$SB/tfout/service.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/service.json"
  jq '.distribution_domain.value = "d999.cloudfront.net" | .web_acl_arn.value = "arn:foreign-acl"' "$SB/tfout/edge.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/edge.json"
  jq '.a_to_b_url.value = "x" | .b_to_a_url.value = "y"' "$SB/tfout/xacct.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/xacct.json"
  c9_expect elbv2.describe-rules '--rule-arns arn:foreign-rule' '--listener-arn arn:listener'
  c9
  assert_status "$rc" 1 "$out"; assert_not_contains "$out" "RESULT: PASS"
  c9_has "FAIL            ALB DNS name: alb_dns_name is 'internal-other.elb.amazonaws.com'"
  c9_has "FAIL            production rule belongs to the listener"
  c9_has "FAIL            distribution domain: distribution_domain is 'd999.cloudfront.net'"
  c9_has "FAIL            WAF attached: the distribution's web ACL is"
  c9_has "FAIL            WAF rules: web_acl_name and web_acl_id name the web ACL"
  c9_has "FAIL            a_to_b_url"; c9_has "FAIL            b_to_a_url"
}
test_c9_alb_identity_failures() {
  c9_setup; echo '{"LoadBalancers":[{"DNSName":"internal-opslab.ap-southeast-1.elb.amazonaws.com","Scheme":"internet-facing","Type":"application","SecurityGroups":["sg-alb"]}]}' > "$SB/resp/any.any.elbv2.describe-load-balancers"; c9
  assert_status "$rc" 1; c9_has "FAIL            ALB scheme: the ALB is 'internet-facing'"
  echo '{"LoadBalancers":[{"DNSName":"internal-opslab.ap-southeast-1.elb.amazonaws.com","Scheme":"internal","Type":"application","SecurityGroups":["sg-other"]}]}' > "$SB/resp/any.any.elbv2.describe-load-balancers"; c9_expect ec2.describe-security-group-rules '--filters Name=group-id,Values=sg-other' '--filters Name=group-id,Values=sg-t' '--filters Name=group-id,Values=sg-nlb'; c9
  assert_status "$rc" 1; c9_has "FAIL            ALB security group: alb_sg_id 'sg-alb' is not one of the groups attached"
  c9_setup; echo '{"LoadBalancers":[{"DNSName":"internal-opslab.ap-southeast-1.elb.amazonaws.com","Scheme":"internal","Type":"application","SecurityGroups":["sg-alb","sg-open"]}]}' > "$SB/resp/any.any.elbv2.describe-load-balancers"
  c9_expect ec2.describe-security-group-rules '--filters Name=group-id,Values=sg-alb' '--filters Name=group-id,Values=sg-open' '--filters Name=group-id,Values=sg-t' '--filters Name=group-id,Values=sg-nlb'
  c9_byid "Name=group-id,Values=sg-open" '{"SecurityGroupRules":[{"IsEgress":false,"CidrIpv4":"0.0.0.0/0","FromPort":80}]}'; c9
  assert_status "$rc" 1; c9_has "FAIL            ALB security group not open to the world: sg-open has 1 ingress"
  c9_setup; echo 'ERR:An error occurred (LoadBalancerNotFound) when calling the DescribeLoadBalancers operation' > "$SB/resp/any.any.elbv2.describe-load-balancers"; c9
  assert_status "$rc" 1; c9_has "FAIL            ALB is the one in the outputs: alb_arn 'arn:alb' names no load balancer"
  c9_setup; echo 'ERR:An error occurred (AccessDenied) when calling the DescribeLoadBalancers operation' > "$SB/resp/any.any.elbv2.describe-load-balancers"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK ALB is the one in the outputs: describe-load-balancers: the call failed"
}
test_c9_listener_and_rule_identity() {
  c9_setup; echo '{"Listeners":[{"LoadBalancerArn":"arn:other-alb","Port":80,"Protocol":"HTTP"}]}' > "$SB/resp/any.any.elbv2.describe-listeners"; c9
  assert_status "$rc" 1; c9_has "FAIL            listener belongs to the ALB: listener_arn is a listener of another load balancer"
  echo '{"Listeners":[{"LoadBalancerArn":"arn:alb","Port":443,"Protocol":"HTTPS"}]}' > "$SB/resp/any.any.elbv2.describe-listeners"; c9
  assert_status "$rc" 1; c9_has "FAIL            listener HTTP:80"
  c9_setup; echo '{"Rules":[{"RuleArn":"arn:rule-of-another-listener"}]}' > "$SB/resp/any.any.elbv2.describe-rules"; c9
  assert_status "$rc" 1 "$out"; c9_has "prod_rule_arn is not a rule of listener_arn"
}
test_c9_edge_identity_failures() {
  c9_setup; c9_dist Deployed "$C9_ACL" "$C9_VO" d999.cloudfront.net; c9
  assert_status "$rc" 1; c9_has "FAIL            distribution domain: distribution_domain is 'd111.cloudfront.net' but distribution_id 'E1' has the domain 'd999.cloudfront.net'"
  c9_setup; c9_dist Deployed "$C9_ACL" "$C9_VO" d111.cloudfront.net "somebody-else"; c9
  assert_status "$rc" 1; c9_has "FAIL            distribution comment"
  c9_setup; echo '{"VpcOrigin":{"VpcOriginEndpointConfig":{"Arn":"arn:other-alb"}}}' > "$SB/resp/any.any.cloudfront.get-vpc-origin"; c9
  assert_status "$rc" 1; c9_has "FAIL            VPC origin points at the ALB: VPC origin vo-1 does not point at alb_arn"
  c9_setup; echo '{"WebACL":{"ARN":"arn:another","Rules":[{"Name":"r"}]}}' > "$SB/resp/any.any.wafv2.get-web-acl"; c9
  assert_status "$rc" 1; c9_has "FAIL            WAF rules: web_acl_name and web_acl_id name the web ACL 'arn:another'"
  c9_setup; printf '{"Distribution":{"Status":"Deployed","DomainName":"d111.cloudfront.net","DistributionConfig":{"Comment":"opslab","WebACLId":"%s","DefaultCacheBehavior":{"ForwardedValues":{}},"Origins":{"Items":%s}}}}' "$C9_ACL" "$C9_VO" > "$SB/resp/any.any.cloudfront.get-distribution"; c9
  assert_status "$rc" 1; c9_has "FAIL            cache policy"
}
test_c9_no_network_means_no_verdict_on_the_alb() {
  c9_setup; rm -f "$SB/curld/front"; c9_curl alb 28 000; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK direct ALB access refused: the front door did not answer from this machine either"
  assert_not_contains "$out" "PASS            direct ALB access refused"
}
test_c9_a_reaches_b_outcomes() {
  c9_setup; c9_curl atob 0 200 '{"target":"partner","upstream_status":503}'; c9
  assert_status "$rc" 1; c9_has "FAIL            A reaches B: the app in A reached partner.opslab.internal but it answered 503"
  c9_curl atob 0 502 '{"target":"partner","error":"i/o timeout"}'; c9
  assert_status "$rc" 1; c9_has "FAIL            A reaches B: the app in A could not call partner.opslab.internal within 5 s: i/o timeout"
  c9_curl atob 0 404 '{"error":"unknown target"}'; c9
  assert_status "$rc" 1; c9_has "does not know the target 'partner'"
  c9_curl atob 0 403 ''; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK A reaches B: HTTP 403"
  rm -f "$SB/curld/atob"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK A reaches B: curl exit 6"
  c9_curl atob 0 200 '{"target":"partner"}'; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK A reaches B: HTTP 200 but no upstream_status"
}
test_c9_xacct_shape_failures() {
  c9_setup; echo '{"RouteTables":[{"Routes":[{"DestinationCidrBlock":"10.60.1.0/24","VpcPeeringConnectionId":"pcx-1"}]}]}' > "$SB/resp/any.any.ec2.describe-route-tables"; c9
  assert_status "$rc" 1; c9_has "FAIL            B route to A's whole range: rt_b_id has no route whose destination is exactly vpc_a_cidr 10.60.0.0/16"
  c9_setup; c9_byid "Name=group-id,Values=sg-nlb" '{"SecurityGroupRules":[{"IsEgress":false,"FromPort":80,"ToPort":80,"ReferencedGroupInfo":{"GroupId":"sg-a"}}]}'; c9
  assert_status "$rc" 1; c9_has "FAIL            partner NLB admits A by CIDR on 80"
  c9_setup; jq '.connection_id.value = "tgw-1"' "$SB/tfout/xacct.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/xacct.json"; c9
  assert_status "$rc" 1; c9_has "FAIL            connection_id: type peering but the id 'tgw-1' does not start with pcx-"
  c9_setup; rm -f "$SB/tfout/partner.json"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK partner NLB admits A by CIDR on 80: needs partner_nlb_sg_id"
  c9_setup; jq '.connection_type.value = "privatelink" | .connection_id.value = "vpce-1"' "$SB/tfout/xacct.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/xacct.json"
  c9_expect ec2.describe-vpc-endpoints '--vpc-endpoint-ids vpce-1'
  echo '{"ServiceConfigurations":[{"NetworkLoadBalancerArns":["arn:nlb"]}]}' > "$SB/resp/B.any.ec2.describe-vpc-endpoint-service-configurations"
  echo '{"VpcEndpoints":[{"VpcEndpointId":"vpce-1","ServiceName":"svc","Tags":[{"Key":"Name","Value":"opslab-to-b"}]}]}' > "$SB/resp/any.any.ec2.describe-vpc-endpoints"; c9
  assert_status "$rc" 0 "$out"; c9_has "PASS            connection_id is an endpoint in A that leads to the partner NLB"
  echo '{"VpcEndpoints":[{"VpcEndpointId":"vpce-1","ServiceName":"svc","Tags":[{"Key":"Name","Value":"x"}]}]}' > "$SB/resp/any.any.ec2.describe-vpc-endpoints"; c9
  assert_status "$rc" 1; c9_has "FAIL            connection_id is A's endpoint: the endpoint has no Name tag starting with opslab"
}
test_c9_service_shape_failures() {
  c9_setup; echo '{"taskDefinition":{"containerDefinitions":[{"name":"web"}]}}' > "$SB/resp/any.any.ecs.describe-task-definition"; c9
  assert_status "$rc" 1; c9_has "FAIL            container named app"
  c9_setup; c9_byid "Name=group-id,Values=sg-t" '{"SecurityGroupRules":[{"IsEgress":false,"FromPort":8080,"ToPort":8080,"CidrIpv4":"10.60.0.0/16"}]}'; c9
  assert_status "$rc" 1; c9_has "FAIL            task security group admits the ALB group on 8080"
}
test_c9_partner_hint_depends_on_the_stack() {
  c9_setup; c9_curl call 28 000; echo '{"resources":[{"type":"aws_lb"}]}' > "$SB/cap/partner/terraform.tfstate"; c9
  c9_has "tf.sh partner apply"; assert_not_contains "$out" "enable_probe"
  rm -f "$SB/cap/partner/terraform.tfstate"; c9
  c9_has "enable_probe=true"; c9_has "Do not run tf.sh partner apply here"
}

# ---- round 2 ----
test_c9_a_caching_default_behavior_fails() {
  c9_setup; c9_policy 0 86400; c9
  assert_status "$rc" 1 "$out"; c9_has "FAIL            cache policy: the default behavior caches"
  c9_policy 5 0; c9
  assert_status "$rc" 1 "$out"; c9_has "FAIL            cache policy: the default behavior caches"
  echo 'ERR:An error occurred (AccessDenied) when calling the ListCachePolicies operation' > "$SB/resp/any.any.cloudfront.list-cache-policies"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK cache policy: list-cache-policies: the call failed"
  echo '{"CachePolicyList":{"Items":[]}}' > "$SB/resp/any.any.cloudfront.list-cache-policies"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK cache policy: policy cp is not in the list-cache-policies answer"
}
test_c9_reference_stack_passes_without_the_partner_root() {
  c9_setup; rm -f "$SB/tfout/partner.json"
  jq '. + {partner_nlb_sg_id: {value: "sg-nlb"}, partner_nlb_arn: {value: "arn:nlb"}}' "$SB/tfout/service.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/service.json"
  c9; assert_status "$rc" 0 "$out"; c9_has "PASS            the partner NLB group admits a CIDR on port 80"
  assert_not_contains "$out" "up.sh day9"
}
test_c9_names_need_the_exact_prefix_pattern() {
  c9_setup; c9_dist Deployed "$C9_ACL" "$C9_VO" d111.cloudfront.net "opslab_edge"; c9
  assert_status "$rc" 1; c9_has "FAIL            distribution comment"
  c9_dist Deployed "$C9_ACL" "$C9_VO" d111.cloudfront.net "opslabx"; c9
  assert_status "$rc" 1; c9_has "FAIL            distribution comment"
  c9_dist Deployed "$C9_ACL" "$C9_VO" d111.cloudfront.net "opslab edge"; c9
  assert_status "$rc" 0 "$out"
  c9_dist Deployed "$C9_ACL" "$C9_VO" d111.cloudfront.net "opslab"; c9
  assert_status "$rc" 0 "$out"
}
test_c9_partner_sg_id_must_be_the_partner_roots() {
  c9_setup; jq '.partner_sg_id.value = "sg-other"' "$SB/tfout/service.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/service.json"; c9
  assert_status "$rc" 1; c9_has "FAIL            partner_sg_id: service.partner_sg_id is 'sg-other' but the partner root's partner_sg_id is 'sg-p'"
}
test_c9_privatelink_endpoint_must_lead_to_the_partner_service() {
  c9_setup; jq '.connection_type.value = "privatelink" | .connection_id.value = "vpce-1"' "$SB/tfout/xacct.json" > "$SB/t" && mv "$SB/t" "$SB/tfout/xacct.json"
  c9_expect ec2.describe-vpc-endpoints '--vpc-endpoint-ids vpce-1'
  c9_expect ec2.describe-vpc-endpoint-service-configurations '--filters Name=service-name,Values=com.amazonaws.vpce.x.vpce-svc-1'
  echo '{"VpcEndpoints":[{"VpcEndpointId":"vpce-1","ServiceName":"com.amazonaws.vpce.x.vpce-svc-1","Tags":[{"Key":"Name","Value":"opslab-to-b"}]}]}' > "$SB/resp/any.any.ec2.describe-vpc-endpoints"
  echo '{"ServiceConfigurations":[{"NetworkLoadBalancerArns":["arn:nlb"]}]}' > "$SB/resp/B.any.ec2.describe-vpc-endpoint-service-configurations"; c9
  assert_status "$rc" 0 "$out"; c9_has "PASS            connection_id is an endpoint in A that leads to the partner NLB"
  echo '{"ServiceConfigurations":[{"NetworkLoadBalancerArns":["arn:another-nlb"]}]}' > "$SB/resp/B.any.ec2.describe-vpc-endpoint-service-configurations"; c9
  assert_status "$rc" 1; c9_has "FAIL            connection_id is A's endpoint: the endpoint's service is not backed by the partner NLB"
  echo '{"ServiceConfigurations":[]}' > "$SB/resp/B.any.ec2.describe-vpc-endpoint-service-configurations"; c9
  assert_status "$rc" 1; c9_has "FAIL            connection_id is A's endpoint: no endpoint service in account B"
  echo '{"ServiceConfigurations":[{"NetworkLoadBalancerArns":["arn:nlb"]}]}' > "$SB/resp/B.any.ec2.describe-vpc-endpoint-service-configurations"
  echo '{"VpcEndpoints":[{"VpcEndpointId":"vpce-1","ServiceName":"com.amazonaws.vpce.x.vpce-svc-1","Tags":[{"Key":"Name","Value":"opslab_to_b"}]}]}' > "$SB/resp/any.any.ec2.describe-vpc-endpoints"; c9
  assert_status "$rc" 1; c9_has "FAIL            connection_id is A's endpoint: the endpoint has no Name tag starting with opslab"
}
test_c9_a_failed_second_describe_services_is_not_a_pass() {
  c9_setup; mkdir -p "$SB/resp/nth"; echo 2 > "$SB/resp/nth/ecs.describe-services"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK service shape: describe-services"
  assert_not_contains "$out" "RESULT: PASS"
}

# ---- minor cleanup ----
test_c9_a_policy_without_a_default_ttl_is_not_a_pass() {
  c9_setup; c9_policies cp:0:none; c9
  assert_status "$rc" 1 "$out"; c9_has "FAIL            cache policy: the default behavior caches"
}
test_c9_the_behavior_that_matches_call_must_not_cache() {
  c9_setup; c9_policies cp:0:0 cp2:0:86400
  c9_dist Deployed "$C9_ACL" "$C9_VO" d111.cloudfront.net opslab-edge '[{"PathPattern":"/other/*","CachePolicyId":"cp2"},{"PathPattern":"/call/*","CachePolicyId":"cp2"}]'; c9
  assert_status "$rc" 1 "$out"; c9_has "FAIL            cache policy: the behavior that serves /call/partner (cp2) caches"
  c9_dist Deployed "$C9_ACL" "$C9_VO" d111.cloudfront.net opslab-edge '[{"PathPattern":"/other/*","CachePolicyId":"cp2"}]'; c9
  assert_status "$rc" 0 "$out"
  c9_dist Deployed "$C9_ACL" "$C9_VO" d111.cloudfront.net opslab-edge '[{"PathPattern":"call/*","CachePolicyId":"cp"}]'; c9
  assert_status "$rc" 0 "$out"
  c9_dist Deployed "$C9_ACL" "$C9_VO" d111.cloudfront.net opslab-edge '[{"PathPattern":"/ca??/part*","CachePolicyId":"cp2"}]'; c9
  assert_status "$rc" 1 "$out"; c9_has "the behavior that serves /call/partner (cp2) caches"
}
test_c9_an_unreadable_partner_sg_id_is_not_skipped() {
  c9_setup; echo '{"resources":[{"type":"aws_lb"}]}' > "$SB/cap/partner/terraform.tfstate"
  echo '{"partner_nlb_sg_id":{"value":"sg-nlb"},"partner_nlb_arn":{"value":"arn:nlb"}}' > "$SB/tfout/partner.json"; c9
  assert_status "$rc" 3 "$out"; c9_has "COULD NOT CHECK partner_sg_id: the partner root has resources but no output partner_sg_id"
}
