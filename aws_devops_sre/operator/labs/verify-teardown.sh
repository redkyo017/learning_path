#!/usr/bin/env bash
# Read-only check that nothing billable survives. Exit 0 only when EVERY check ran and found nothing
# disallowed; any AWS error, unreadable page, empty or malformed answer, or unreachable account is a FAIL
# that names the call, and the script never says "clean" in that case.
#
#   verify-teardown.sh [--allow-edge]
#
# Looks in account A, and in account B when ENABLE_ACCOUNT_B=true, in ap-southeast-1 AND us-east-1, plus
# the global services (CloudFront, Route 53, S3, WAF CLOUDFRONT scope). It reports by TYPE, so untagged
# leftovers show up too (NAT gateways, Elastic IPs, running ECS tasks, load balancers, transit gateways,
# endpoints, Lattice, CloudFront, WAF, hosted zones, public IPs, instances), and by NAME for free things
# that hide cost or clutter (clusters, log groups, S3 buckets with the name prefix).
# --allow-edge (mid-course, after `down.sh` without --all) accepts, in ACCOUNT A ONLY: CloudFront
# distributions, ACM certificates and WAF log groups, plus the base layer (ECR repository and images,
# VPCs), which are then INFO. In account B the flag accepts ONLY the two base VPCs, whose Name is exactly
# <prefix>-b or <prefix>-overlap, in ap-southeast-1 (free, and `down.sh` without --all keeps base); any other
# VPC carrying the prefix, any us-east-1 VPC and every other B item stays a leftover. WAF web ACLs and
# CloudFront VPC origins are never allowed: `down.sh` must have removed them. Without the flag, the base
# layer counts as a leftover too.
# With ENABLE_ACCOUNT_B=false account B is NOT checked: the result then reads "CLEAN for account A" and
# the script fails if any layer state still holds resources on the aws.partner provider (account B).
# Paging: this script relies on the AWS CLI's automatic pagination (it never passes --max-items or
# --no-paginate); wafv2 has no CLI pagination, so its NextMarker is followed here (at most 20 pages).
# If any answer still carries a continuation token or IsTruncated=true, that is a FAIL (page unread).
# Only describe-/list- calls are made, through the account-guarded wrappers.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=lib/days.sh
. "$HERE/lib/days.sh"

usage() {
  cat <<'EOT'
usage: verify-teardown.sh [--allow-edge]
Read-only. Exit 0 only if every check ran and nothing disallowed was found.
  --allow-edge  mid-course: in account A only, accept CloudFront distributions, ACM certificates, WAF log groups
                and base items (ECR, VPCs) as INFO; in account B only the VPCs named exactly <prefix>-b and
                <prefix>-overlap in ap-southeast-1 are accepted. WAF web ACLs, CloudFront VPC origins and
                any other item in B are never accepted.
EOT
}
allow_edge=0
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  --allow-edge) allow_edge=1; shift ;;
esac
[ $# -eq 0 ] || { usage >&2; exit 2; }

load_env
lab_clean_env
# a fault drill leaves STATE_DIR/hold.json; never name the fault or the side here.
if [ -e "$STATE_DIR/hold.json" ] || [ -L "$STATE_DIR/hold.json" ]; then
  warn "a fault drill is active: run ./fault.sh restore first."
  :
fi
require_region
require_account A
[ "$ENABLE_ACCOUNT_B" != true ] || require_account B
OUT_DIR=$(lab_out_dir) || exit 1
command -v jq >/dev/null 2>&1 || die "jq not found on PATH; cannot read any answer, so nothing can be verified."

ERRF=$(mktemp "${TMPDIR:-$HOME}/opslab-verify.XXXXXX") || die "cannot create a scratch file"
trap 'rm -f "$ERRF"' EXIT

nchecks=0; nfail=0; nleft=0; LAST_OUT=; NEXT_MARKER=; CHK_FOLLOW=0; CHK_K=

JQD='def need($k): if (.[$k] | type) == "array" then .[$k] else error("missing array " + $k) end;
def tg: ((.Tags // .tags // []) | if type == "array" then (map({((.Key // .key)): (.Value // .value)}) | add // {}) else {} end);
def nm: (tg.Name // "");
'
GUARD='([.. | objects | (.NextToken, .nextToken, .NextMarker, .NextContinuationToken, .ContinuationToken) | select(. != null and . != "")] | length) + ([.. | objects | .IsTruncated? | select(. == true)] | length)'
GUARD_FOLLOW='([.. | objects | (.NextToken, .nextToken, .NextContinuationToken, .ContinuationToken) | select(. != null and . != "")] | length) + ([.. | objects | .IsTruncated? | select(. == true)] | length)'

bad_check() { nfail=$((nfail+1)); echo "FAIL     $*"; }

_report() { # _report TAG LINE   (LINE = class|text)
  local cls=${2%%|*} txt=${2#*|}
  case "$cls" in
    bad) nleft=$((nleft+1)); echo "LEFTOVER [$1] $txt" ;;
    base) if [ "$allow_edge" = 1 ] && [ "${1%%/*}" = A ]; then echo "INFO     [$1] $txt (base layer; allowed with --allow-edge)"; else nleft=$((nleft+1)); echo "LEFTOVER [$1] $txt"; fi ;;
    base_b) if [ "$allow_edge" = 1 ]; then echo "INFO     [$1] $txt (base layer VPC in B; allowed with --allow-edge)"; else nleft=$((nleft+1)); echo "LEFTOVER [$1] $txt"; fi ;;   # only F_VPCS assigns this class
    edge) if [ "$allow_edge" = 1 ] && [ "${1%%/*}" = A ]; then echo "ALLOWED  [$1] $txt (--allow-edge)"; else nleft=$((nleft+1)); echo "LEFTOVER [$1] $txt"; fi ;;
    info) echo "INFO     [$1] $txt" ;;
    *) bad_check "[$1] internal error: unknown class '$cls' in '$2'" ;;
  esac
}

# _check_page TAG FN FILTER SERVICE VERB [args] : one call. Returns 0 only when the answer was read in full.
_check_page() {
  local tag=$1 fn=$2 filter=$3; shift 3
  local label="[$tag] $1 $2" out rc err tokens lines line guard=$GUARD
  [ "$CHK_FOLLOW" != 1 ] || guard=$GUARD_FOLLOW
  nchecks=$((nchecks+1)); NEXT_MARKER=; LAST_OUT=
  out=$("$fn" "$@" --output json 2>"$ERRF"); rc=$?
  err=$(head -c 400 "$ERRF" | tr '\n' ' ')
  if [ $rc -ne 0 ]; then bad_check "$label: the call failed (exit $rc): $err"; return 1; fi
  if [ -z "$out" ]; then bad_check "$label: empty answer"; return 1; fi
  printf '%s' "$out" | jq -e 'type == "object"' >/dev/null 2>&1 || { bad_check "$label: answer is not a JSON object"; return 1; }
  tokens=$(printf '%s' "$out" | jq -r "$guard" 2>/dev/null) || { bad_check "$label: could not inspect the answer for more pages"; return 1; }
  if [ "$tokens" != 0 ]; then bad_check "$label: the answer has more pages that were not read (continuation token or IsTruncated)"; return 1; fi
  lines=$(printf '%s' "$out" | jq -r --arg p "$NAME_PREFIX" --arg d "$DOMAIN_NAME" --arg k "$CHK_K" --arg t "$tag" "$JQD $filter" 2>"$ERRF") \
    || { bad_check "$label: the answer does not have the expected shape ($(head -c 200 "$ERRF" | tr '\n' ' '))"; return 1; }
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    _report "$tag" "$line"
  done <<EOF
$lines
EOF
  LAST_OUT=$out
  if [ "$CHK_FOLLOW" = 1 ]; then NEXT_MARKER=$(printf '%s' "$out" | jq -r '.NextMarker // empty' 2>/dev/null) || { bad_check "$label: cannot read NextMarker"; return 1; }; fi
  return 0
}

# check TAG FN FILTER SERVICE VERB [args] : follows wafv2 NextMarker pages when CHK_FOLLOW=1
check() {
  local tag=$1 fn=$2 filter=$3; shift 3
  local n=0 mk=
  while :; do
    if [ -n "$mk" ]; then _check_page "$tag" "$fn" "$filter" "$@" --next-marker "$mk" || return 1
    else _check_page "$tag" "$fn" "$filter" "$@" || return 1; fi
    [ -n "$NEXT_MARKER" ] || return 0
    mk=$NEXT_MARKER; n=$((n+1))
    [ "$n" -lt 20 ] || { bad_check "[$tag] $1 $2: more than 20 pages; refusing to guess"; return 1; }
  done
}

F_NAT='need("NatGateways")[] | select(.State != "deleted" and .State != "failed") | "bad|nat-gateway \(.NatGatewayId) \(.State)"'
F_EIP='need("Addresses")[] | select(.AssociationId == null or (nm | contains($p))) | "bad|elastic-ip \(.PublicIp // .AllocationId) \(if .AssociationId == null then "unattached" else "tagged with the prefix" end)"'
F_CLUSTERS='need("clusterArns")[] | select(contains($p)) | "bad|ecs-cluster \(.)"'
F_TDF='need("families")[] | select(startswith($p)) | "info|ecs-task-definition-family \(.) has ACTIVE revisions (kept by design so a rollback can use them; not removed by destroy)"'
F_TASKS='need("taskArns")[] | "bad|ecs-task-running \(.)"'
F_ELB='need("LoadBalancers")[] | "bad|load-balancer \(.LoadBalancerName) (\(.Type))"'
F_TGW='need("TransitGateways")[] | select(.State != "deleted" and .State != "failed") | "bad|transit-gateway \(.TransitGatewayId) \(.State)"'
F_TGWA='need("TransitGatewayVpcAttachments")[] | select(.State != "deleted" and .State != "failed") | "bad|transit-gateway-attachment \(.TransitGatewayAttachmentId) \(.State)"'
# an interface endpoint can bill in any state but deleted, whatever the owner of the service answered
# (https://aws.amazon.com/privatelink/pricing/: "irrespective of the state of its association with the service")
F_VPCE='need("VpcEndpoints")[] | select(.State != "deleted") | select(.VpcEndpointType != "Gateway" or (nm | contains($p))) | "bad|vpc-endpoint \(.VpcEndpointId) \(.VpcEndpointType) \(.ServiceName)"'
F_VPCES='need("ServiceConfigurations")[] | select(.ServiceState != "Deleted" and .ServiceState != "Deleting") | "bad|vpc-endpoint-service \(.ServiceId) \(.ServiceName // "")"'
F_PEER='need("VpcPeeringConnections")[] | select((.Status.Code // "") | IN("active","pending-acceptance","provisioning","initiating-request")) | "bad|vpc-peering \(.VpcPeeringConnectionId) \(.Status.Code)"'
F_ENI='need("NetworkInterfaces")[] | select(.Association.PublicIp != null) | "bad|public-ip \(.Association.PublicIp) on \(.NetworkInterfaceId)"'
F_EC2='need("Reservations")[] | .Instances[]? | select(.State.Name != "terminated") | "bad|ec2-instance \(.InstanceId) \(.State.Name)"'
F_LAT='need("items")[] | "bad|vpc-lattice-\($k) \(.name // .id // "?")"'
F_WAF_R='need("WebACLs")[] | "bad|waf-web-acl-regional \(.Name)"'
F_WAF_C='need("WebACLs")[] | "bad|waf-web-acl-cloudfront \(.Name)"'
F_LOGS='need("logGroups")[] | select(.logGroupName | contains($p)) | "\(if (.logGroupName | startswith("aws-waf-logs-")) then "edge" else "bad" end)|log-group \(.logGroupName)"'
F_ACM='need("CertificateSummaryList")[] | "edge|acm-certificate \(.DomainName // "?") \(.CertificateArn // "")"'
F_VPCS='need("Vpcs")[] | select(nm | contains($p)) | (if ($t | startswith("A/")) then "base" elif $t == "B/ap-southeast-1" and (nm == $p + "-b" or nm == $p + "-overlap") then "base_b" else "bad" end) + "|vpc \(.VpcId) \(nm)"'
F_ECR_REPOS='need("repositories")[] | select(.repositoryName | contains($p)) | "base|ecr-repository \(.repositoryName)"'
F_ECR_IMAGES='need("imageDetails") | "base|ecr-images \(length) image(s)"'
F_ALARM='(need("MetricAlarms") + (.CompositeAlarms // []))[] | select(.AlarmName | contains($p)) | "bad|cloudwatch-alarm \(.AlarmName)"'
F_S3='need("Buckets")[] | select(.Name | contains($p)) | "bad|s3-bucket \(.Name)"'
F_CF='(.DistributionList | if type == "object" then (.Items // []) else error("missing DistributionList") end)[] | "edge|cloudfront-distribution \(.Id) \(.DomainName // "") \(.Status // "")"'
F_CFVO='(.VpcOriginList | if type == "object" then (.Items // []) else error("missing VpcOriginList") end)[] | "bad|cloudfront-vpc-origin \(.Id) \(.Name // "")"'
F_R53='need("HostedZones")[] | if .Config.PrivateZone == true then "bad|route53-private-zone \(.Name)" elif ($d != "" and (((.Name | rtrimstr(".") | ascii_downcase) as $n | ($d | ascii_downcase) as $dl | $dl == $n or ($dl | endswith("." + $n))))) then "info|route53-zone \(.Name) (holds or contains your domain; not created by the labs)" else "bad|route53-public-zone \(.Name)" end'

# region_checks TAG FN : everything that lives in one account and one region
region_checks() {
  local tag=$1 fn=$2 c k r
  check "$tag" "$fn" "$F_NAT" ec2 describe-nat-gateways
  check "$tag" "$fn" "$F_EIP" ec2 describe-addresses
  if check "$tag" "$fn" "$F_CLUSTERS" ecs list-clusters; then
    for c in $(printf '%s' "$LAST_OUT" | jq -r '.clusterArns[]'); do
      check "$tag" "$fn" "$F_TASKS" ecs list-tasks --cluster "$c"
    done
  fi
  check "$tag" "$fn" "$F_TDF" ecs list-task-definition-families --status ACTIVE --family-prefix "$NAME_PREFIX"
  check "$tag" "$fn" "$F_ELB" elbv2 describe-load-balancers
  check "$tag" "$fn" "$F_TGW" ec2 describe-transit-gateways
  check "$tag" "$fn" "$F_TGWA" ec2 describe-transit-gateway-vpc-attachments
  check "$tag" "$fn" "$F_VPCE" ec2 describe-vpc-endpoints
  check "$tag" "$fn" "$F_VPCES" ec2 describe-vpc-endpoint-service-configurations
  check "$tag" "$fn" "$F_PEER" ec2 describe-vpc-peering-connections
  check "$tag" "$fn" "$F_ENI" ec2 describe-network-interfaces
  check "$tag" "$fn" "$F_EC2" ec2 describe-instances
  for k in service-networks services resource-configurations resource-gateways; do
    CHK_K=${k%s}
    check "$tag" "$fn" "$F_LAT" vpc-lattice "list-$k"
  done
  CHK_K=
  CHK_FOLLOW=1; check "$tag" "$fn" "$F_WAF_R" wafv2 list-web-acls --scope REGIONAL --limit 100; CHK_FOLLOW=0
  check "$tag" "$fn" "$F_LOGS" logs describe-log-groups
  check "$tag" "$fn" "$F_ALARM" cloudwatch describe-alarms
  check "$tag" "$fn" "$F_ACM" acm list-certificates --includes keyTypes=RSA_1024,RSA_2048,RSA_3072,RSA_4096,EC_prime256v1,EC_secp384r1,EC_secp521r1
  check "$tag" "$fn" "$F_VPCS" ec2 describe-vpcs
  if check "$tag" "$fn" "$F_ECR_REPOS" ecr describe-repositories; then
    for r in $(printf '%s' "$LAST_OUT" | jq -r --arg p "$NAME_PREFIX" '.repositories[] | select(.repositoryName | contains($p)) | .repositoryName'); do
      check "$tag repo=$r" "$fn" "$F_ECR_IMAGES" ecr describe-images --repository-name "$r"
    done
  fi
}

# account_checks TAG FN_HOME FN_USE1 : one account, both regions, then its global services
account_checks() {
  local t=$1 home=$2 use1=$3
  echo "--- account $t: $REGION"
  region_checks "$t/$REGION" "$home"
  echo "--- account $t: us-east-1"
  region_checks "$t/us-east-1" "$use1"
  echo "--- account $t: global services"
  check "$t/global" "$home" "$F_S3" s3api list-buckets
  check "$t/global" "$use1" "$F_CF" cloudfront list-distributions
  check "$t/global" "$use1" "$F_CFVO" cloudfront list-vpc-origins
  check "$t/global" "$use1" "$F_R53" route53 list-hosted-zones
  CHK_FOLLOW=1; check "$t/global" "$use1" "$F_WAF_C" wafv2 list-web-acls --scope CLOUDFRONT --limit 100; CHK_FOLLOW=0
}

account_checks A aws_a aws_use1

if [ "$ENABLE_ACCOUNT_B" = true ]; then
  account_checks B aws_b aws_b_use1
else
  # B is off: account B is NOT checked. That is only acceptable when no layer state holds B resources.
  # All of them: LAYERS_DIR, the reference layers and the Day 9 roots (capstone/work), each directory once.
  sdirs=$(state_dirs) || { bad_check "[B] cannot list the state directories"; sdirs=; }
  while IFS='|' read -r l root; do
    [ -n "$l" ] || continue
    nb=$(LAYERS_DIR=$root; layer_b_count "$l") || { bad_check "[B] cannot read the $l state ($root) to see whether account B still has resources"; nb=0; }
    if [ "$nb" != 0 ]; then
      bad_check "[B] layer $l ($([ "$l" = partner ] && layer_dir partner || echo "$root")) still holds $nb resource(s) in account B but ENABLE_ACCOUNT_B=false, so B is NOT checked and can still bill. Set it to true, run ./down.sh --all (Day 9 roots: capstone/teardown.md), then verify again."
    fi
  done <<EOF
$sdirs
EOF
  case "$ACCOUNT_B_ID" in
    ''|222222222222) echo "NOTE     account B is disabled and no B account is configured" ;;
    *) echo "WARN     ENABLE_ACCOUNT_B=false: account $ACCOUNT_B_ID is NOT checked. Anything you built there stays unverified." >&2 ;;
  esac
fi

# states built in another account: the checks above looked in the wrong place
if problem=$(identity_problem "$OUT_DIR"); then
  [ -z "$problem" ] || bad_check "$problem"
else bad_check "cannot read every state to compare its account with lab.env"; fi

# the name prefix is what most of the by-name checks match on
if [ -f "$OUT_DIR/name_prefix" ] && [ "$(cat "$OUT_DIR/name_prefix")" != "$NAME_PREFIX" ]; then
  bad_check "NAME_PREFIX is '$NAME_PREFIX' but the labs were built with '$(cat "$OUT_DIR/name_prefix")': by-name checks would miss resources. Restore the old NAME_PREFIX and verify again."
fi

echo
if [ "$nchecks" -eq 0 ]; then
  echo "NOT VERIFIED: no check ran."; exit 1
fi
if [ "$nfail" -gt 0 ]; then
  echo "NOT VERIFIED: $nfail check(s) could not run or could not be read, $nleft leftover(s) found ($nchecks calls). This is NOT a clean result."
  exit 1
fi
if [ "$nleft" -gt 0 ]; then
  echo "NOT CLEAN: $nleft item(s) found; all $nchecks calls ran. Review each one (remove what the labs created; leave what is yours), then run this again."
  exit 1
fi
if [ "$ENABLE_ACCOUNT_B" = true ]; then
  echo "CLEAN: all $nchecks checks ran and found nothing disallowed$([ "$allow_edge" = 1 ] && echo ' (edge and base items were allowed)')."
else
  echo "CLEAN for account A: all $nchecks checks ran and found nothing disallowed$([ "$allow_edge" = 1 ] && echo ' (edge and base items were allowed)'); account B was NOT checked (ENABLE_ACCOUNT_B=false)."
fi
exit 0
