#!/usr/bin/env bash
# Day 6 read-only helper for the origin move. Only describe/get/list calls, plus dig.
#
#   lockdown.sh state        ALB scheme, the ALB security group's ingress, the distribution's origins, the VPC origin status
#   lockdown.sh dns          what the ALB DNS name resolves to from here (private addresses = internal ALB)
#   lockdown.sh wait-origin  poll until the VPC origin status is Deployed (the page says up to 15 minutes; polls 20 minutes)
# The request around CloudFront is Day 4's:  ./day04/edge-probe.sh direct
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: lockdown.sh state | dns | wait-origin
Read-only. Run from aws_devops_sre/operator/labs.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -eq 1 ] || { usage >&2; exit 2; }
cmd=$1
case "$cmd" in state|dns|wait-origin) ;; *) usage >&2; exit 2 ;; esac

load_env
lab_clean_env
require_region
require_account A

out_of() { # out_of LAYER NAME -> value; dies when the layer has no such output (null)
  local v
  v=$(tf_out "$1" "$2") || exit 1
  [ "$v" != null ] || die "$1 output '$2' is null: that layer is not applied (or the resource is off in this state)."
  printf '%s' "$v"
}

case "$cmd" in
  state)
    command -v jq >/dev/null 2>&1 || die "jq not found on PATH"
    alb=$(out_of service alb_arn) || exit 1
    sg=$(out_of service alb_sg_id) || exit 1
    dist=$(out_of edge distribution_id) || exit 1
    bad=0
    echo "== ALB"
    albline=$(aws_a elbv2 describe-load-balancers --load-balancer-arns "$alb" --output text --query 'LoadBalancers[0].[Scheme,State.Code,DNSName]') || die "COULD NOT READ the ALB"
    case "$albline" in None*|"") die "describe-load-balancers returned no load balancer for $alb: cannot judge the scheme" ;; esac
    printf '%s\n' "$albline"
    echo "== ALB security group $sg (ingress)"
    sgjs=$(aws_a ec2 describe-security-groups --group-ids "$sg" --output json) || die "COULD NOT READ the security group"
    printf '%s' "$sgjs" | jq -e '(.SecurityGroups | type) == "array" and (.SecurityGroups | length) == 1' >/dev/null 2>&1 \
      || die "describe-security-groups returned no group for $sg: cannot judge the ingress rules"
    printf '%s' "$sgjs" | jq -r '.SecurityGroups[0].IpPermissions[]? | "  \(.IpProtocol) \(.FromPort)-\(.ToPort)  prefix lists=\([.PrefixListIds[]?.PrefixListId] | join(","))  cidrs=\([.IpRanges[]?.CidrIp] | join(","))  ipv6=\([.Ipv6Ranges[]?.CidrIpv6] | join(","))  source groups=\([.UserIdGroupPairs[]?.GroupId] | join(","))"' || die "could not parse the security group"
    pls=$(printf '%s' "$sgjs" | jq -r '.SecurityGroups[0].IpPermissions[]?.PrefixListIds[]?.PrefixListId') || die "could not parse the prefix lists"
    if ! printf '%s' "$sgjs" | jq -e '[.SecurityGroups[0].IpPermissions[]?] | length > 0' >/dev/null 2>&1; then
      echo "  no ingress rule: CloudFront cannot reach the ALB"; bad=1
    fi
    for pl in $pls; do
      nm=$(aws_a ec2 describe-managed-prefix-lists --prefix-list-ids "$pl" --query 'PrefixLists[0].PrefixListName' --output text) || die "COULD NOT READ prefix list $pl"
      echo "  $pl is '$nm'"
      if [ "$nm" != com.amazonaws.global.cloudfront.origin-facing ]; then echo "  NOT THE CLOUDFRONT PREFIX LIST: $pl is not com.amazonaws.global.cloudfront.origin-facing"; bad=1; fi
    done
    if printf '%s' "$sgjs" | jq -e '[.SecurityGroups[0].IpPermissions[]? | (.IpRanges[]?.CidrIp), (.Ipv6Ranges[]?.CidrIpv6)] | any(. == "0.0.0.0/0" or . == "::/0")' >/dev/null 2>&1; then
      echo "  OPEN TO THE WORLD: a 0.0.0.0/0 or ::/0 rule is present. The origin is not locked down."; bad=1
    elif printf '%s' "$sgjs" | jq -e '[.SecurityGroups[0].IpPermissions[]? | (.IpRanges[]?.CidrIp), (.Ipv6Ranges[]?.CidrIpv6)] | length > 0' >/dev/null 2>&1; then
      echo "  NOT THE PREFIX LIST: an address range is allowed in. This layer admits the CloudFront prefix list only."; bad=1
    fi
    if printf '%s' "$sgjs" | jq -e '[.SecurityGroups[0].IpPermissions[]?.UserIdGroupPairs[]?] | length > 0' >/dev/null 2>&1; then
      echo "  note: a security-group source is present. The other AWS option is the service-managed CloudFront-VPCOrigins-Service-SG; this layer uses the prefix list, so find out where this one came from."
    fi
    echo "== distribution $dist: origins"
    djs=$(aws_a cloudfront get-distribution --id "$dist" --output json --query 'Distribution.DistributionConfig.Origins.Items[].{Domain:DomainName,Custom:CustomOriginConfig.OriginProtocolPolicy,VpcOrigin:VpcOriginConfig.VpcOriginId}') || die "COULD NOT READ the distribution"
    printf '%s' "$djs" | jq -r '.[] | "  \(.Domain)  custom origin protocol=\(.Custom // "-")  vpc origin id=\(.VpcOrigin // "-")"' || die "could not parse the distribution"
    vo=$(printf '%s' "$djs" | jq -r '[.[].VpcOrigin | select(. != null and . != "")] | first // empty')
    if [ -n "$vo" ]; then
      echo "== VPC origin $vo"
      vst=$(aws_a cloudfront get-vpc-origin --id "$vo" --output text --query 'VpcOrigin.[Status,VpcOriginEndpointConfig.OriginProtocolPolicy,VpcOriginEndpointConfig.HTTPPort,VpcOriginEndpointConfig.HTTPSPort]') || { echo "  COULD NOT READ the VPC origin"; vst=; bad=1; }
      echo "  $vst"
      case "$vst" in None*|"") echo "  the VPC origin has no status: the answer is empty or unknown"; bad=1 ;; esac
    else
      echo "== no VPC origin on the distribution"
    fi
    [ "$bad" = 0 ] || exit 1
    ;;
  dns)
    command -v dig >/dev/null 2>&1 || die "dig not found on PATH"
    name=$(out_of service alb_dns_name) || exit 1
    ips=$(dig +time=3 +tries=1 +short A "$name") || die "COULD NOT RUN dig A $name"
    ips=$(printf '%s\n' "$ips" | /usr/bin/grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$')
    [ -n "$ips" ] || { echo "dig returned no IPv4 address for $name (no answer, or the name no longer exists)"; exit 2; }
    pub=0
    for ip in $ips; do
      case "$ip" in
        10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) echo "  $ip  private (RFC 1918)" ;;
        *) echo "  $ip  PUBLIC"; pub=1 ;;
      esac
    done
    if [ "$pub" = 1 ]; then echo "The name resolves to a public address: the ALB is internet-facing."; exit 1; fi
    echo "Private addresses only: an internal ALB. The name still resolves from the internet; the addresses are not reachable from it."
    ;;
  wait-origin)
    dist=$(out_of edge distribution_id) || exit 1
    vo=$(out_of edge vpc_origin_id) || exit 1
    i=0
    while [ "$i" -lt 60 ]; do
      st=$(aws_a cloudfront get-vpc-origin --id "$vo" --query 'VpcOrigin.Status' --output text) || exit 1
      echo "$(date '+%H:%M:%S') VPC origin $vo status: $st"
      [ "$st" != None ] || die "the VPC origin has no status ('None'): the id may be wrong or the answer empty"
      [ "$st" != Deployed ] || { ok "VPC origin is Deployed. Now wait for the distribution: ./day04/edge-probe.sh wait"; exit 0; }
      i=$((i+1)); sleep 20
    done
    die "VPC origin still not Deployed after 20 minutes (the page says up to 15). Look at ./day06/lockdown.sh state and the ALB state."
    ;;
esac
