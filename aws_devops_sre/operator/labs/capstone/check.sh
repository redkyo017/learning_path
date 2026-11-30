#!/usr/bin/env bash
# Day 9 capstone, Part 1: objective checks of YOUR stack. Read-only: describe/get/list calls and plain HTTP requests.
#
#   check.sh            run every check against the stack under $LAYERS_DIR (default labs/capstone/work)
#   check.sh -h         this text
#
# Exit codes
#   0  every check passed (a pass for Part 1)
#   1  at least one check FAILED, or the guard refused (wrong account or Region, missing tool or lab.env)
#   2  usage
#   3  no check failed, but at least one COULD NOT CHECK (a tool, DNS or API error, an empty or unreadable
#      answer). That is never a pass: fix what the line says and run again
#   4  account B is off (ENABLE_ACCOUNT_B=false): the account A checks passed and the B checks were skipped.
#      This is a rehearsal, not a Part 1 pass
# The stack is found only through the Terraform outputs of the contract (see content/capstone.md). The guard
# (load_env, region, account) runs before any AWS call. Every output is also tied to the resource it names
# (the ALB's DNS name and security groups, the listener, the VPC origin, the distribution's domain, the web ACL)
# so that an output pointing at somebody else's resource does not pass. Only describe/get/list calls and plain
# HTTP requests are made. DOMAIN_NAME must be empty: Day 9 runs without a domain, so the certificate outputs may be null.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LAYERS_DIR=${LAYERS_DIR:-$HERE/work}
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: check.sh
Part 1 checks of your capstone stack (outputs of base, service, edge, xacct under $LAYERS_DIR, default
labs/capstone/work). Read-only. Exit: 0 pass, 1 fail, 2 usage, 3 could not check (not a pass),
4 account B off (rehearsal, not a pass).
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -eq 0 ] || { usage >&2; exit 2; }

load_env
lab_clean_env
[ -z "$DOMAIN_NAME" ] || die "DOMAIN_NAME is set in lab.env. Day 9 runs without a domain: see the setup in labs/capstone/README.md (remove the reference edge, then empty DOMAIN_NAME). Nothing was checked."
require_region
require_account A
[ "$ENABLE_ACCOUNT_B" != true ] || require_account B
command -v jq >/dev/null 2>&1 || die "jq not found on PATH"
command -v terraform >/dev/null 2>&1 || die "terraform not found on PATH"
command -v curl >/dev/null 2>&1 || die "curl not found on PATH"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/capstone-check.XXXXXX") || die "cannot create a temp directory"
trap 'rm -rf "$TMP"' EXIT
NPASS=0; NFAIL=0; NCNC=0; NSKIP=0
pass() { NPASS=$((NPASS+1)); echo "PASS            $1"; }
failc() { NFAIL=$((NFAIL+1)); echo "FAIL            $1: $2"; }
cnc() { NCNC=$((NCNC+1)); echo "COULD NOT CHECK $1: $2"; }
skip() { NSKIP=$((NSKIP+1)); echo "SKIPPED         $1: $2"; }
B_ON=0; [ "$ENABLE_ACCOUNT_B" = true ] && B_ON=1

# ---- outputs ----------------------------------------------------------------------------------------
# ov LAYER NAME : value on stdout. rc 0 value; rc 1 null, absent or empty; rc 2 the output could not be read.
load_layer() { # fills $TMP/out.LAYER.json once; rc 0 ok, 1 no directory, 2 terraform failed or not an object
  local l=$1 d=$LAYERS_DIR/$1 j
  [ "$l" != partner ] || d=$(layer_dir partner)
  [ -f "$TMP/out.$l.json" ] && return 0
  [ -f "$TMP/out.$l.bad" ] && return "$(cat "$TMP/out.$l.bad")"
  if [ ! -d "$d" ]; then echo 1 > "$TMP/out.$l.bad"; return 1; fi
  j=$(terraform -chdir="$d" output -json 2>/dev/null) && printf '%s' "$j" | jq -e 'type == "object"' >/dev/null 2>&1 \
    || { echo 2 > "$TMP/out.$l.bad"; return 2; }
  printf '%s' "$j" > "$TMP/out.$l.json"
}
ov() {
  local v
  load_layer "$1" || return 2
  v=$(jq -r --arg k "$2" 'if has($k) and .[$k].value != null then (.[$k].value | if type == "string" then . else tojson end) else empty end' "$TMP/out.$1.json") || return 2
  [ -n "$v" ] || return 1
  printf '%s' "$v"
}
declared() { # declared LAYER NAME : an output block with that name exists in the layer's .tf files
  local f
  for f in "$LAYERS_DIR/$1"/*.tf; do
    [ -f "$f" ] || continue
    /usr/bin/grep -Eq "^[[:space:]]*output[[:space:]]+\"$2\"[[:space:]]*\{" "$f" && return 0
  done
  return 1
}
get() { # get VAR LAYER NAME : VAR=value, rc 0; rc 1 when it is not usable
  local v
  v=$(ov "$2" "$3") || { printf -v "$1" '%s' ''; return 1; }
  printf -v "$1" '%s' "$v"
}

has_prefix() { # the pattern the lab's own tools accept for a name: PREFIX, PREFIX-... or PREFIX ...
  case "$1" in "$NAME_PREFIX"|"$NAME_PREFIX"-*|"$NAME_PREFIX"\ *) return 0 ;; esac
  return 1
}
# pov NAME : a partner output, from the partner root of this lab or, on the reference stack, from the service layer
pov() { ov partner "$1" 2>/dev/null || ov service "$1" 2>/dev/null; }

contract_one() { # contract_one LAYER NAME required|nullable|b|bnullable
  local l=$1 n=$2 mode=$3 rc
  case "$mode" in b|bnullable) if [ "$B_ON" = 0 ]; then skip "output $l.$n" "account B is off"; return; fi ;; esac
  if [ ! -d "$LAYERS_DIR/$l" ]; then failc "output $l.$n" "the directory $LAYERS_DIR/$l does not exist. Build the $l root there."; return; fi
  if ! declared "$l" "$n"; then failc "output $l.$n" "no output \"$n\" block in $LAYERS_DIR/$l/*.tf. Declare it (the name is fixed by the contract)."; return; fi
  ov "$l" "$n" > /dev/null; rc=$?
  case "$mode:$rc" in
    *:0) pass "output $l.$n" ;;
    nullable:1|bnullable:1) pass "output $l.$n (declared; null is allowed)" ;;
    *:1) failc "output $l.$n" "declared but null, empty or absent in state. Apply the layer, or the resource it points at does not exist." ;;
    *) cnc "output $l.$n" "terraform output -json failed in $LAYERS_DIR/$l (not initialised, corrupt state?)" ;;
  esac
}
check_contract() {
  local n
  for n in vpc_a_id vpc_a_cidr public_subnet_ids private_subnet_ids rt_public_a_id rt_private_a_ids ecr_repo_url diag_role_arn_a; do contract_one base "$n" required; done
  for n in vpc_b_id vpc_b_cidr subnets_b rt_b_id vpc_overlap_id subnets_overlap diag_role_arn_b; do contract_one base "$n" b; done
  for n in alb_arn alb_dns_name alb_sg_id listener_arn prod_rule_arn tg_blue_arn cluster_name service_name task_family task_sg_id app_log_group alb_logs_bucket scalable_resource_id; do contract_one service "$n" required; done
  for n in tg_green_arn test_rule_arn; do contract_one service "$n" nullable; done
  for n in partner_cluster partner_service partner_sg_id; do contract_one service "$n" b; done
  for n in distribution_id distribution_domain web_acl_arn web_acl_name web_acl_id vpc_origin_id; do contract_one edge "$n" required; done
  contract_one edge cert_arn_regional nullable
  contract_one edge cert_arn_use1 nullable
  for n in connection_type connection_id a_to_b_url b_to_a_url; do contract_one xacct "$n" b; done
  if [ "$B_ON" = 1 ]; then
    local ct
    if get ct xacct connection_type; then
      case "$ct" in
        peering|tgw|privatelink) pass "connection type '$ct' is one the brief allows" ;;
        *) failc "connection type" "'$ct' is not peering, tgw or privatelink. The brief needs both directions on port 80; Lattice resource gives A to B only." ;;
      esac
    fi
  fi
}

# ---- AWS reads --------------------------------------------------------------------------------------
# awsj WHICH args... : JSON in J, error text in E; rc 0 valid JSON object, 1 call failed, 2 empty or not an object,
# 3 the answer carries a continuation token (a page was not read)
awsj() {
  local w=$1 rc; shift
  J=; E=
  case "$w" in
    a) J=$(aws_a "$@" --output json 2>"$TMP/err") ;;
    b) J=$(aws_b "$@" --output json 2>"$TMP/err") ;;
    u) J=$(aws_use1 "$@" --output json 2>"$TMP/err") ;;
  esac
  rc=$?
  E=$(cat "$TMP/err" 2>/dev/null)
  [ "$rc" -eq 0 ] || return 1
  printf '%s' "$J" | jq -e 'type == "object"' >/dev/null 2>&1 || return 2
  printf '%s' "$J" | jq -e '[.. | objects | (.NextToken // .NextMarker // .nextToken // empty)] | length == 0' >/dev/null 2>&1 || return 3
  return 0
}
why() { # why RC : plain words for an awsj return code
  case "$1" in
    1) echo "the call failed (${E:-no message})" ;;
    2) echo "the answer was empty or not JSON" ;;
    3) echo "the answer has a continuation token: a page was not read" ;;
  esac
}

check_targets() {
  local rule tgs tg n healthy total=0 ok=0 states rc svc cl sn
  if ! get rule service prod_rule_arn; then cnc "healthy targets" "needs service.prod_rule_arn (see the output checks)"; return; fi
  awsj a elbv2 describe-rules --rule-arns "$rule"; rc=$?
  if [ $rc -ne 0 ]; then cnc "healthy targets" "describe-rules: $(why $rc)"; return; fi
  printf '%s' "$J" | jq -e '.Rules | length == 1' >/dev/null 2>&1 || { cnc "healthy targets" "describe-rules did not return exactly one rule"; return; }
  tgs=$(printf '%s' "$J" | jq -r '[.Rules[0].Actions[]? | select(.Type == "forward") | (.ForwardConfig.TargetGroups // [{TargetGroupArn: .TargetGroupArn, Weight: 1}])[] | select((.Weight // 1) > 0) | .TargetGroupArn] | unique | .[]') \
    || { cnc "healthy targets" "could not read the rule's actions"; return; }
  if [ -z "$tgs" ]; then failc "healthy targets" "the production rule forwards to no target group with weight above 0"; return; fi
  healthy=0; states=
  for tg in $tgs; do
    awsj a elbv2 describe-target-health --target-group-arn "$tg"; rc=$?
    if [ $rc -ne 0 ]; then cnc "healthy targets" "describe-target-health: $(why $rc)"; return; fi
    printf '%s' "$J" | jq -e '.TargetHealthDescriptions | type == "array"' >/dev/null 2>&1 || { cnc "healthy targets" "no TargetHealthDescriptions array in the answer"; return; }
    n=$(printf '%s' "$J" | jq -r '[.TargetHealthDescriptions[] | select(.TargetHealth.State == "healthy")] | length') || { cnc "healthy targets" "could not count targets"; return; }
    healthy=$((healthy + n))
    total=$((total + $(printf '%s' "$J" | jq -r '.TargetHealthDescriptions | length')))
    states="$states $(printf '%s' "$J" | jq -r '[.TargetHealthDescriptions[].TargetHealth.State] | join(",")')"
  done
  if [ "$total" -eq 0 ]; then failc "healthy targets" "no target is registered behind the production rule"; return; fi
  if [ "$healthy" -lt 2 ]; then failc "healthy targets" "$healthy healthy of $total (states:$states). The brief needs at least 2 healthy targets."; return; fi
  if [ "$healthy" -ne "$total" ]; then failc "healthy targets" "$healthy healthy of $total (states:$states). Wait for draining or initial targets, then rerun."; return; fi
  pass "healthy targets: $healthy of $total"
  if get cl service cluster_name && get sn service service_name; then
    awsj a ecs describe-services --cluster "$cl" --services "$sn"; rc=$?
    if [ $rc -ne 0 ]; then cnc "ECS service steady" "describe-services: $(why $rc)"; return; fi
    svc=$(printf '%s' "$J" | jq -r 'if (.services | length) == 1 and (.failures | length) == 0 then .services[0] | "\(.status) \(.desiredCount) \(.runningCount)" else empty end') || svc=
    [ -n "$svc" ] || { failc "ECS service steady" "describe-services did not return exactly the one service $sn"; return; }
    set -- $svc
    if [ "$1" != ACTIVE ]; then failc "ECS service steady" "status is $1, not ACTIVE"
    elif [ "$2" -lt 2 ]; then failc "ECS service steady" "desired count is $2; the brief needs at least 2"
    elif [ "$2" != "$3" ]; then failc "ECS service steady" "desired $2 but running $3: not steady yet"
    else pass "ECS service steady: $3 running"; fi
  else
    cnc "ECS service steady" "needs service.cluster_name and service.service_name"
  fi
}

check_scaling() {
  local rid cl sn rc mn mx np
  if ! get rid service scalable_resource_id; then cnc "scaling target" "needs service.scalable_resource_id (see the output checks)"; return; fi
  if get cl service cluster_name && get sn service service_name; then
    [ "$rid" = "service/$cl/$sn" ] || { failc "scaling target" "scalable_resource_id is '$rid' but the service is 'service/$cl/$sn'"; return; }
  else
    cnc "scaling target" "needs service.cluster_name and service.service_name to compare"; return
  fi
  awsj a application-autoscaling describe-scalable-targets --service-namespace ecs --scalable-dimension ecs:service:DesiredCount --resource-ids "$rid"; rc=$?
  if [ $rc -ne 0 ]; then cnc "scaling target" "describe-scalable-targets: $(why $rc)"; return; fi
  printf '%s' "$J" | jq -e '.ScalableTargets | length == 1' >/dev/null 2>&1 || { failc "scaling target" "no scalable target registered for $rid"; return; }
  mn=$(printf '%s' "$J" | jq -r '.ScalableTargets[0].MinCapacity // empty'); mx=$(printf '%s' "$J" | jq -r '.ScalableTargets[0].MaxCapacity // empty')
  case "$mn$mx" in ''|*[!0-9]*) cnc "scaling target" "min or max capacity unreadable"; return ;; esac
  if [ "$mn" -lt 2 ] || [ "$mx" -lt 4 ] || [ "$mn" -ge "$mx" ]; then failc "scaling target" "min $mn, max $mx. The brief needs min 2 or more and max 4 or more."; return; fi
  awsj a application-autoscaling describe-scaling-policies --service-namespace ecs --resource-id "$rid"; rc=$?
  if [ $rc -ne 0 ]; then cnc "scaling policy" "describe-scaling-policies: $(why $rc)"; return; fi
  printf '%s' "$J" | jq -e '.ScalingPolicies | type == "array"' >/dev/null 2>&1 || { cnc "scaling policy" "no ScalingPolicies array in the answer"; return; }
  np=$(printf '%s' "$J" | jq -r '.ScalingPolicies | length') || { cnc "scaling policy" "could not count policies"; return; }
  if [ "$np" -lt 1 ]; then failc "scaling policy" "the target exists (min $mn, max $mx) but has no policy: it will never scale"; return; fi
  pass "scaling target min $mn max $mx with $np policy(ies)"
}

# curl wrapper: HC = http code ("000" when none), CRC = curl exit code
fetch() {
  HC=$(curl -sS -o "$TMP/body" -w '%{http_code}' --noproxy '*' --connect-timeout 5 --max-time 15 "$@" 2>"$TMP/cerr"); CRC=$?
}

# check_alb: the ALB the outputs name is the one that matters (an output must not point at somebody else's resource)
check_alb() {
  local alb dns sg lst rule rc real scheme type sgs g n open
  if ! get alb service alb_arn; then cnc "ALB is the one in the outputs" "needs service.alb_arn (see the output checks)"; return; fi
  awsj a elbv2 describe-load-balancers --load-balancer-arns "$alb"; rc=$?
  if [ $rc -eq 1 ] && printf '%s' "$E" | /usr/bin/grep -q 'LoadBalancerNotFound'; then failc "ALB is the one in the outputs" "alb_arn '$alb' names no load balancer"; return; fi
  if [ $rc -ne 0 ]; then cnc "ALB is the one in the outputs" "describe-load-balancers: $(why $rc)"; return; fi
  printf '%s' "$J" | jq -e '.LoadBalancers | length == 1' >/dev/null 2>&1 || { failc "ALB is the one in the outputs" "alb_arn did not return exactly one load balancer"; return; }
  real=$(printf '%s' "$J" | jq -r '.LoadBalancers[0].DNSName // empty'); scheme=$(printf '%s' "$J" | jq -r '.LoadBalancers[0].Scheme // empty')
  type=$(printf '%s' "$J" | jq -r '.LoadBalancers[0].Type // "application"'); sgs=$(printf '%s' "$J" | jq -r '.LoadBalancers[0].SecurityGroups // [] | .[]')
  if ! get dns service alb_dns_name; then cnc "ALB DNS name" "needs service.alb_dns_name"
  elif [ "$real" != "$dns" ]; then failc "ALB DNS name" "alb_dns_name is '$dns' but the load balancer alb_arn has the DNS name '$real'"
  else pass "alb_dns_name belongs to alb_arn"; fi
  if [ "$type" != application ]; then failc "ALB type" "alb_arn is a $type load balancer, the brief needs an application load balancer"
  elif [ "$scheme" != internal ]; then failc "ALB scheme" "the ALB is '$scheme', not internal (private subnets, reached through the VPC origin)"
  else pass "the ALB is internal"; fi
  if get sg service alb_sg_id; then
    case " $(printf '%s' "$sgs" | tr '\n' ' ') " in
      *" $sg "*) pass "alb_sg_id is attached to the ALB" ;;
      *) failc "ALB security group" "alb_sg_id '$sg' is not one of the groups attached to the ALB ($(printf '%s' "$sgs" | tr '\n' ' '))" ;;
    esac
  else cnc "ALB security group" "needs service.alb_sg_id"; fi
  [ -n "$sgs" ] || { cnc "ALB security group not open to the world" "the ALB reports no security groups"; return; }
  for g in $sgs; do
    awsj a ec2 describe-security-group-rules --filters "Name=group-id,Values=$g"; rc=$?
    if [ $rc -ne 0 ]; then cnc "ALB security group not open to the world" "describe-security-group-rules for $g: $(why $rc)"; continue; fi
    printf '%s' "$J" | jq -e '.SecurityGroupRules | type == "array" and length > 0' >/dev/null 2>&1 || { cnc "ALB security group not open to the world" "no rules returned for $g"; continue; }
    open=$(printf '%s' "$J" | jq -r '[.SecurityGroupRules[] | select(.IsEgress == false and (.CidrIpv4 == "0.0.0.0/0" or .CidrIpv6 == "::/0"))] | length') || { cnc "ALB security group not open to the world" "could not read the rules of $g"; continue; }
    if [ "$open" -gt 0 ]; then failc "ALB security group not open to the world" "$g has $open ingress rule(s) from 0.0.0.0/0 or ::/0"; else pass "ALB security group $g has no rule from the whole internet"; fi
  done
  if get lst service listener_arn; then
    awsj a elbv2 describe-listeners --listener-arns "$lst"; rc=$?
    if [ $rc -ne 0 ]; then cnc "listener belongs to the ALB" "describe-listeners: $(why $rc)"
    elif ! printf '%s' "$J" | jq -e '.Listeners | length == 1' >/dev/null 2>&1; then failc "listener belongs to the ALB" "listener_arn did not return exactly one listener"
    elif [ "$(printf '%s' "$J" | jq -r '.Listeners[0].LoadBalancerArn // empty')" != "$alb" ]; then failc "listener belongs to the ALB" "listener_arn is a listener of another load balancer than alb_arn"
    elif ! printf '%s' "$J" | jq -e '.Listeners[0].Port == 80 and .Listeners[0].Protocol == "HTTP"' >/dev/null 2>&1; then failc "listener HTTP:80" "the listener is not HTTP on port 80 (the capstone has no certificate)"
    else pass "the listener is HTTP:80 on alb_arn"; fi
    if get rule service prod_rule_arn; then
      awsj a elbv2 describe-rules --listener-arn "$lst"; rc=$?
      if [ $rc -ne 0 ]; then cnc "production rule belongs to the listener" "describe-rules: $(why $rc)"
      elif printf '%s' "$J" | jq -e --arg r "$rule" '[.Rules[]? | .RuleArn] | index($r) != null' >/dev/null 2>&1; then pass "prod_rule_arn is a rule of listener_arn"
      else failc "production rule belongs to the listener" "prod_rule_arn is not a rule of listener_arn"; fi
    fi
  else cnc "listener belongs to the ALB" "needs service.listener_arn"; fi
}

# net_probe: sets NET to up, down or unknown. A timeout from your laptop only means "locked down" when the front door
# answers from the same machine; otherwise it may be your own network.
net_probe() {
  local dom
  NET=unknown
  get dom edge distribution_domain || return 0
  fetch "https://$dom/healthz"
  if [ "$CRC" -eq 0 ]; then NET=up; else NET=down; fi
}

check_direct_alb() {
  local dns
  if ! get dns service alb_dns_name; then cnc "direct ALB access refused" "needs service.alb_dns_name"; return; fi
  net_probe
  if [ "$NET" != up ]; then cnc "direct ALB access refused" "the front door did not answer from this machine either, so a timeout would prove nothing about the ALB. Fix your network or the edge first. Not a pass."; return; fi
  fetch "http://$dns/healthz"
  case "$CRC" in
    28) pass "direct ALB access refused: the connection timed out" ;;
    7) cnc "direct ALB access refused" "connection refused (curl exit 7): something at that address answered with a reset, or your network did. A locked-down ALB times out. Not a pass." ;;
    0) failc "direct ALB access refused" "the ALB answered HTTP $HC to a request from your machine. Nothing but CloudFront (or the VPC) may reach it." ;;
    52|56) failc "direct ALB access refused" "a connection to the ALB was made (curl exit $CRC). Nothing but CloudFront may reach it." ;;
    6) cnc "direct ALB access refused" "could not resolve $dns (curl exit 6). A resolver that drops private answers causes this. Try another network or resolver. Not a pass." ;;
    *) cnc "direct ALB access refused" "curl exit $CRC: $(head -c 200 "$TMP/cerr"). Not a pass." ;;
  esac
}

XSS='/echo?q=%3Cscript%3Ealert(1)%3C%2Fscript%3E'
# check_distribution: the distribution the outputs name is deployed, has this domain, uses this VPC origin (which points at
# alb_arn) and this web ACL
check_distribution() {
  local dom did acl vo alb rc st attached real comment cpid callid pat id
  get dom edge distribution_domain; get did edge distribution_id
  awsj a cloudfront get-distribution --id "$did"; rc=$?
  if [ $rc -ne 0 ]; then cnc "distribution deployed" "get-distribution: $(why $rc)"; return; fi
  st=$(printf '%s' "$J" | jq -r '.Distribution.Status // empty'); attached=$(printf '%s' "$J" | jq -r '.Distribution.DistributionConfig.WebACLId // ""')
  real=$(printf '%s' "$J" | jq -r '.Distribution.DomainName // empty'); comment=$(printf '%s' "$J" | jq -r '.Distribution.DistributionConfig.Comment // ""')
  case "$st" in
    Deployed) pass "distribution status Deployed" ;;
    '') cnc "distribution deployed" "no status in the answer" ;;
    *) failc "distribution deployed" "status is $st; wait until Deployed, then rerun" ;;
  esac
  if [ -z "$real" ]; then cnc "distribution domain" "no DomainName in the answer"
  elif [ "$real" != "$dom" ]; then failc "distribution domain" "distribution_domain is '$dom' but distribution_id '$did' has the domain '$real'"
  else pass "distribution_domain belongs to distribution_id"; fi
  if has_prefix "$comment"; then pass "the distribution comment starts with $NAME_PREFIX"; else failc "distribution comment" "the comment is '$comment'; it must be $NAME_PREFIX, or start with '$NAME_PREFIX-' or '$NAME_PREFIX ' (the lab's tools find your resources by name)"; fi
  cpid=$(printf '%s' "$J" | jq -r '.Distribution.DistributionConfig.DefaultCacheBehavior | if ((.CachePolicyId // "") != "" and (.ForwardedValues == null)) then .CachePolicyId else empty end')
  [ -n "$cpid" ] || failc "cache policy" "the default cache behavior must use a CachePolicyId and no legacy ForwardedValues"
  callid=   # the ordered behavior that serves GET /call/partner (the first whose pattern matches), if any
  while IFS=$'\t' read -r pat id; do
    [ -n "$pat" ] || continue
    case "call/partner" in ${pat#/}) callid=$id; break ;; esac
  done <<EOT
$(printf '%s' "$J" | jq -r '.Distribution.DistributionConfig.CacheBehaviors.Items // [] | .[] | "\(.PathPattern)\t\(.CachePolicyId // "")"')
EOT
  if get vo edge vpc_origin_id; then
    if printf '%s' "$J" | jq -e --arg v "$vo" '[.Distribution.DistributionConfig.Origins.Items[]? | .VpcOriginConfig.VpcOriginId // empty] | index($v) != null' >/dev/null 2>&1; then pass "an origin uses the VPC origin"; else failc "VPC origin used" "no origin of the distribution uses VPC origin $vo"; fi
    if get alb service alb_arn; then
      awsj a cloudfront get-vpc-origin --id "$vo"; rc=$?
      if [ $rc -ne 0 ]; then cnc "VPC origin points at the ALB" "get-vpc-origin: $(why $rc)"
      elif [ "$(printf '%s' "$J" | jq -r '.VpcOrigin.VpcOriginEndpointConfig.Arn // empty')" = "$alb" ]; then pass "the VPC origin points at alb_arn"
      else failc "VPC origin points at the ALB" "VPC origin $vo does not point at alb_arn"; fi
    else cnc "VPC origin points at the ALB" "needs service.alb_arn"; fi
  else cnc "VPC origin used" "needs edge.vpc_origin_id"; fi
  if get acl edge web_acl_arn; then
    if [ -z "$attached" ] || [ "$attached" = null ]; then failc "WAF attached" "the distribution has no web ACL"
    elif [ "$attached" != "$acl" ]; then failc "WAF attached" "the distribution's web ACL is '$attached', not edge.web_acl_arn '$acl'"
    else pass "WAF attached to the distribution"; fi
  else cnc "WAF attached" "needs edge.web_acl_arn"; fi
  [ -z "$cpid" ] || check_no_caching "$cpid" "the default behavior"
  [ -z "$callid" ] || check_no_caching "$callid" "the behavior that serves /call/partner ($callid)"
}

# check_no_caching: the default behavior must not cache. /call/NAME sends no Cache-Control, so a policy whose default TTL is above
# 0 would replay one answer and hide a broken connection from the A-to-B check and from the drills.
check_no_caching() {
  local rc cfg
  awsj a cloudfront list-cache-policies; rc=$?
  if [ $rc -ne 0 ]; then cnc "cache policy" "list-cache-policies: $(why $rc)"; return; fi
  cfg=$(printf '%s' "$J" | jq -c --arg id "$1" '[.CachePolicyList.Items[]? | .CachePolicy | select(.Id == $id) | .CachePolicyConfig][0] // empty')
  if [ -z "$cfg" ]; then cnc "cache policy" "policy $1 is not in the list-cache-policies answer"; return; fi
  if printf '%s' "$cfg" | jq -e '(.MinTTL // 0) == 0 and (.DefaultTTL // 86400) == 0' >/dev/null 2>&1; then pass "$2 does not cache (default TTL 0)"
  else failc "cache policy" "$2 caches (the policy's default TTL is above 0 or not set, which means 86400, or its minimum TTL is above 0). Use a policy that does not cache, for example the managed CachingDisabled: a cached answer would hide a broken connection"; fi
}

check_waf_rules() {
  local aclname aclid acl rc real
  if get aclname edge web_acl_name && get aclid edge web_acl_id && get acl edge web_acl_arn; then
    awsj u wafv2 get-web-acl --scope CLOUDFRONT --name "$aclname" --id "$aclid"; rc=$?
    if [ $rc -ne 0 ]; then cnc "WAF rules" "get-web-acl: $(why $rc)"; return; fi
    real=$(printf '%s' "$J" | jq -r '.WebACL.ARN // empty')
    if [ -z "$real" ]; then cnc "WAF rules" "no ARN in the get-web-acl answer"
    elif [ "$real" != "$acl" ]; then failc "WAF rules" "web_acl_name and web_acl_id name the web ACL '$real', not web_acl_arn '$acl'"
    elif printf '%s' "$J" | jq -e '(.WebACL.Rules | type == "array") and (.WebACL.Rules | length) >= 1' >/dev/null 2>&1; then pass "web ACL has $(printf '%s' "$J" | jq -r '.WebACL.Rules | length') rule(s)"
    else failc "WAF rules" "the web ACL has no rules"; fi
  else cnc "WAF rules" "needs edge.web_acl_name, edge.web_acl_id and edge.web_acl_arn"; fi
}

check_front_door() {
  local dom fronted
  get dom edge distribution_domain || { cnc "front door" "needs edge.distribution_domain"; return; }
  fetch "https://$dom/healthz"
  fronted=0
  if [ "$CRC" -ne 0 ]; then cnc "front door answers /healthz" "curl exit $CRC: $(head -c 200 "$TMP/cerr"). Not a pass."; fronted=2
  elif [ "$HC" = 200 ]; then pass "front door answers /healthz with 200"; fronted=1
  else failc "front door answers /healthz" "HTTP $HC from https://$dom/healthz (wanted 200)"; fi
  fetch "https://$dom$XSS"
  if [ "$CRC" -ne 0 ]; then cnc "WAF blocks a test request" "curl exit $CRC: $(head -c 200 "$TMP/cerr"). Not a pass."
  elif [ "$HC" = 403 ] && [ "$fronted" = 1 ]; then pass "WAF blocks a script-in-query request with 403"
  elif [ "$HC" = 403 ] && [ "$fronted" = 2 ]; then cnc "WAF blocks a test request" "403, but /healthz could not be checked, so it is unknown whether this 403 comes from the web ACL. Not a pass."
  elif [ "$HC" = 403 ]; then failc "WAF blocks a test request" "403, but /healthz did not answer 200, so this 403 may not come from the web ACL"
  else failc "WAF blocks a test request" "HTTP $HC for a request with <script> in the query (wanted 403). Is the web ACL in count mode, or does no rule match?"; fi
}

check_edge() {
  local did dom
  if ! get did edge distribution_id || ! get dom edge distribution_domain; then cnc "front door" "needs edge.distribution_domain and edge.distribution_id"; return; fi
  check_distribution
  check_waf_rules
  check_front_door
}

# check_service_shape: what the fault tooling and the ALB design rely on in the service (read-only)
check_service_shape() {
  local cl sn tsg asg td rc
  get cl service cluster_name && get sn service service_name || return 0
  awsj a ecs describe-services --cluster "$cl" --services "$sn"; rc=$?
  if [ $rc -ne 0 ]; then cnc "service shape" "describe-services: $(why $rc). The container and the task security group were not checked"; return; fi
  td=$(printf '%s' "$J" | jq -r '.services[0].taskDefinition // empty')
  if [ -z "$td" ]; then cnc "container named app" "no task definition in describe-services"
  else
    awsj a ecs describe-task-definition --task-definition "$td"; rc=$?
    if [ $rc -ne 0 ]; then cnc "container named app" "describe-task-definition: $(why $rc)"
    elif printf '%s' "$J" | jq -e '[.taskDefinition.containerDefinitions[]?.name] | index("app") != null' >/dev/null 2>&1; then pass "the task definition has a container named app"
    else failc "container named app" "no container named 'app' in $td (your resources are found by this name)"; fi
  fi
  if get tsg service task_sg_id && get asg service alb_sg_id; then
    awsj a ec2 describe-security-group-rules --filters "Name=group-id,Values=$tsg"; rc=$?
    if [ $rc -ne 0 ]; then cnc "task security group admits the ALB group on 8080" "describe-security-group-rules: $(why $rc)"
    elif printf '%s' "$J" | jq -e --arg g "$asg" '[.SecurityGroupRules[]? | select(.IsEgress == false and .FromPort == 8080 and .ToPort == 8080 and .ReferencedGroupInfo.GroupId == $g)] | length >= 1' >/dev/null 2>&1; then pass "the task security group admits the ALB security group on 8080"
    else failc "task security group admits the ALB group on 8080" "$tsg has no ingress rule on 8080 that references the ALB security group $asg"; fi
  fi
}

# partner_hint: how to open the partner task for the one test. Only the partner root of THIS lab can do it; on the
# reference stack (the partner comes from the service layer) the probe setting of the service layer does.
partner_hint() {
  local d
  d=$(layer_dir partner)
  if [ -f "$d/terraform.tfstate" ] && jq -e '(.resources | length) > 0' "$d/terraform.tfstate" >/dev/null 2>&1; then
    echo "Open it for this one test: ./tf.sh partner apply -var \"probe_cidrs=[\\\"<your MY_IP_CIDR>\\\"]\" and close it after with ./tf.sh partner apply."
  else
    echo "The partner here comes from the reference service layer: ./tf.sh service apply -var enable_probe=true opens it, ./tf.sh service apply closes it. Do not run tf.sh partner apply here: it would build a second partner with the same names."
  fi
}

# check_a_to_b: A calls B through the distribution (GET /call/partner is served by A's task). No opening is needed.
check_a_to_b() {
  local dom up err
  get dom edge distribution_domain || { cnc "A reaches B" "needs edge.distribution_domain"; return; }
  fetch "https://$dom/call/partner?c=$$"
  if [ "$CRC" -ne 0 ]; then cnc "A reaches B" "curl exit $CRC: $(head -c 200 "$TMP/cerr"). Not a pass."; return; fi
  case "$HC" in
    200)
      up=$(jq -r '.upstream_status // empty' "$TMP/body" 2>/dev/null) || up=
      case "$up" in
        200) pass "A reaches B: the app in A called partner.$NAME_PREFIX.internal and got 200" ;;
        '') cnc "A reaches B" "HTTP 200 but no upstream_status in the body" ;;
        *) failc "A reaches B" "the app in A reached partner.$NAME_PREFIX.internal but it answered $up (wanted 200): the partner NLB, its listener or its task in B" ;;
      esac ;;
    502) err=$(jq -r '.error // empty' "$TMP/body" 2>/dev/null | head -c 200)
      failc "A reaches B" "the app in A could not call partner.$NAME_PREFIX.internal within 5 s: ${err:-no detail}. Work down: name, route or endpoint, security groups on the partner NLB." ;;
    404) failc "A reaches B" "the app in A does not know the target 'partner': check TARGETS in the task definition" ;;
    *) cnc "A reaches B" "HTTP $HC from /call/partner through the distribution (it may be the WAF or the origin, not the connection)" ;;
  esac
}

# partner_missing WHAT : the message for a partner output that cannot be read (never steers a reference-stack run to up.sh day9)
partner_root_has_resources() {
  local d; d=$(layer_dir partner)
  [ -f "$d/terraform.tfstate" ] && jq -e '(.resources | length) > 0' "$d/terraform.tfstate" >/dev/null 2>&1
}
partner_missing() {
  if partner_root_has_resources; then
    echo "the partner root has no output $1 (./tf.sh partner output shows what it has)"
  else
    echo "needs $1 from the partner root (./up.sh day9 builds it) or, on the reference stack, from the service layer's outputs, and neither has it"
  fi
}

check_connection_id() {
  local ct cid rc ep sn arn tags t ok svc
  get ct xacct connection_type; get cid xacct connection_id
  case "$ct" in
    peering) case "$cid" in pcx-*) pass "connection_id is a peering connection id" ;; *) failc "connection_id" "type peering but the id '$cid' does not start with pcx-" ;; esac ;;
    tgw) case "$cid" in tgw-*) pass "connection_id is a transit gateway id" ;; *) failc "connection_id" "type tgw but the id '$cid' does not start with tgw-" ;; esac ;;
    privatelink)
      awsj a ec2 describe-vpc-endpoints --vpc-endpoint-ids "$cid"; rc=$?
      if [ $rc -ne 0 ]; then cnc "connection_id is A's endpoint" "describe-vpc-endpoints: $(why $rc)"; return; fi
      if ! printf '%s' "$J" | jq -e '.VpcEndpoints | length == 1' >/dev/null 2>&1; then failc "connection_id is A's endpoint" "type privatelink: connection_id '$cid' is not an endpoint in account A"; return; fi
      sn=$(printf '%s' "$J" | jq -r '.VpcEndpoints[0].ServiceName // empty'); tags=$(printf '%s' "$J" | jq -r '.VpcEndpoints[0].Tags[]? | select(.Key == "Name") | .Value')
      ok=0; while IFS= read -r t; do [ -z "$t" ] || ! has_prefix "$t" || ok=1; done <<EOT
$tags
EOT
      if [ "$ok" = 0 ]; then failc "connection_id is A's endpoint" "the endpoint has no Name tag starting with $NAME_PREFIX (the name is $NAME_PREFIX, or begins with '$NAME_PREFIX-' or '$NAME_PREFIX ')"; return; fi
      [ -n "$sn" ] || { cnc "connection_id is A's endpoint" "no ServiceName in the endpoint"; return; }
      awsj b ec2 describe-vpc-endpoint-service-configurations --filters "Name=service-name,Values=$sn"; rc=$?
      if [ $rc -ne 0 ]; then cnc "connection_id is A's endpoint" "describe-vpc-endpoint-service-configurations in B: $(why $rc)"; return; fi
      if ! printf '%s' "$J" | jq -e '(.ServiceConfigurations | length) >= 1' >/dev/null 2>&1; then failc "connection_id is A's endpoint" "no endpoint service in account B has the name $sn"; return; fi
      if ! arn=$(pov partner_nlb_arn); then cnc "connection_id is A's endpoint" "$(partner_missing partner_nlb_arn)"; return; fi
      if printf '%s' "$J" | jq -e --arg a "$arn" '[.ServiceConfigurations[]?.NetworkLoadBalancerArns[]?] | index($a) != null' >/dev/null 2>&1; then pass "connection_id is an endpoint in A that leads to the partner NLB"
      else failc "connection_id is A's endpoint" "the endpoint's service is not backed by the partner NLB: it is not the connection to the partner"; fi ;;
  esac
}

check_b_route() {
  local ct rt acl rc
  get ct xacct connection_type
  { [ "$ct" = peering ] || [ "$ct" = tgw ]; } || return 0
  get rt base rt_b_id && get acl base vpc_a_cidr || return 0
  awsj b ec2 describe-route-tables --route-table-ids "$rt"; rc=$?
  if [ $rc -ne 0 ]; then cnc "B route to A's whole range" "describe-route-tables: $(why $rc)"
  elif printf '%s' "$J" | jq -e --arg c "$acl" '[.RouteTables[0].Routes[]? | select(.DestinationCidrBlock == $c)] | length >= 1' >/dev/null 2>&1; then pass "B's route table has a route to exactly $acl"
  else failc "B route to A's whole range" "rt_b_id has no route whose destination is exactly vpc_a_cidr $acl (a route to a subnet range does not count)"; fi
}

check_partner_refs() {
  local nlb rc mine theirs
  if get theirs service partner_sg_id; then
    if mine=$(ov partner partner_sg_id 2>/dev/null); then
      if [ "$mine" = "$theirs" ]; then pass "partner_sg_id is the partner service's group"
      else failc "partner_sg_id" "service.partner_sg_id is '$theirs' but the partner root's partner_sg_id is '$mine'"; fi
    elif partner_root_has_resources; then cnc "partner_sg_id" "the partner root has resources but no output partner_sg_id, so it cannot be compared (./tf.sh partner output)"
    fi
  fi
  if ! nlb=$(pov partner_nlb_sg_id); then cnc "partner NLB admits A by CIDR on 80" "$(partner_missing partner_nlb_sg_id)"; return; fi
  awsj b ec2 describe-security-group-rules --filters "Name=group-id,Values=$nlb"; rc=$?
  if [ $rc -ne 0 ]; then cnc "partner NLB admits A by CIDR on 80" "describe-security-group-rules: $(why $rc)"
  elif printf '%s' "$J" | jq -e '[.SecurityGroupRules[]? | select(.IsEgress == false and .FromPort == 80 and .CidrIpv4 != null)] | length >= 1' >/dev/null 2>&1; then pass "the partner NLB group admits a CIDR on port 80"
  else failc "partner NLB admits A by CIDR on 80" "$nlb has no ingress rule on port 80 from a CIDR (a rule that references a security group does not count: your resources are found by this rule)"; fi
}

# check_xacct_shape: the names, routes, rules and ids the lab's tools find your resources by (read-only)
check_xacct_shape() {
  local a2b b2a
  get a2b xacct a_to_b_url && { [ "$a2b" = "http://partner.$NAME_PREFIX.internal" ] && pass "a_to_b_url" || failc "a_to_b_url" "is '$a2b', the brief fixes http://partner.$NAME_PREFIX.internal"; }
  get b2a xacct b_to_a_url && { [ "$b2a" = "http://team.$NAME_PREFIX.internal" ] && pass "b_to_a_url" || failc "b_to_a_url" "is '$b2a', the brief fixes http://team.$NAME_PREFIX.internal"; }
  check_connection_id
  check_b_route
  check_partner_refs
}

check_b_to_a() {
  local cl sn rc task eni ip code up err
  if ! get cl service partner_cluster || ! get sn service partner_service; then cnc "B reaches A" "needs service.partner_cluster and service.partner_service"; return; fi
  awsj b ecs list-tasks --cluster "$cl" --service-name "$sn" --desired-status RUNNING; rc=$?
  if [ $rc -ne 0 ]; then cnc "B reaches A" "list-tasks: $(why $rc)"; return; fi
  task=$(printf '%s' "$J" | jq -r '.taskArns[0] // empty') || task=
  if [ -z "$task" ]; then failc "B reaches A" "no RUNNING partner task in $cl/$sn. Run ./up.sh day9."; return; fi
  awsj b ecs describe-tasks --cluster "$cl" --tasks "$task"; rc=$?
  if [ $rc -ne 0 ]; then cnc "B reaches A" "describe-tasks: $(why $rc)"; return; fi
  eni=$(printf '%s' "$J" | jq -r '[.tasks[0].attachments[]? | select(.type == "ElasticNetworkInterface") | .details[] | select(.name == "networkInterfaceId") | .value][0] // empty') || eni=
  if [ -z "$eni" ]; then cnc "B reaches A" "no network interface on the partner task"; return; fi
  awsj b ec2 describe-network-interfaces --network-interface-ids "$eni"; rc=$?
  if [ $rc -ne 0 ]; then cnc "B reaches A" "describe-network-interfaces: $(why $rc)"; return; fi
  ip=$(printf '%s' "$J" | jq -r '.NetworkInterfaces[0].Association.PublicIp // empty') || ip=
  case "$ip" in ''|*[!0-9.]*) cnc "B reaches A" "the partner task has no usable public IP ('$ip')"; return ;; esac
  fetch "http://$ip:8080/call/team"
  if [ "$CRC" -ne 0 ]; then
    cnc "B reaches A" "could not reach the partner task from your machine (curl exit $CRC). $(partner_hint) Not a pass."
    return
  fi
  case "$HC" in
    200)
      up=$(jq -r '.upstream_status // empty' "$TMP/body" 2>/dev/null) || up=
      case "$up" in
        200) pass "B reaches A: the partner app called team.$NAME_PREFIX.internal and got 200" ;;
        '') cnc "B reaches A" "HTTP 200 from the partner app but no upstream_status in the body" ;;
        *) failc "B reaches A" "the partner app reached team.$NAME_PREFIX.internal but it answered $up (wanted 200): the listener, rule or app on A's side" ;;
      esac ;;
    502) err=$(jq -r '.error // empty' "$TMP/body" 2>/dev/null | head -c 200)
      failc "B reaches A" "the partner app could not call team.$NAME_PREFIX.internal within 5 s: ${err:-no detail}. Work down: name, route or endpoint, security groups, listener." ;;
    *) cnc "B reaches A" "the partner app answered HTTP $HC to /call/team (404 means it does not know 'team')" ;;
  esac
}

echo "Capstone Part 1 checks. Stack: $LAYERS_DIR. Account A $ACCOUNT_A_ID$([ "$B_ON" = 1 ] && echo ", account B $ACCOUNT_B_ID" || echo ", account B OFF")."
check_contract
check_targets
check_service_shape
check_scaling
check_alb
check_direct_alb
check_edge
if [ "$B_ON" = 1 ]; then check_xacct_shape; check_a_to_b; check_b_to_a; else skip "A reaches B" "account B is off"; skip "B reaches A" "account B is off"; fi
echo "---- $NPASS passed, $NFAIL failed, $NCNC could not check, $NSKIP skipped"
if [ "$NFAIL" -gt 0 ]; then echo "RESULT: FAIL (exit 1)"; exit 1; fi
if [ "$NCNC" -gt 0 ]; then echo "RESULT: COULD NOT CHECK everything (exit 3): this is not a pass"; exit 3; fi
if [ "$B_ON" = 0 ]; then echo "RESULT: REHEARSAL (exit 4): account A checks passed, B checks skipped, not a capstone pass"; exit 4; fi
echo "RESULT: PASS (exit 0): Part 1 complete"
exit 0
