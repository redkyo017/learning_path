#!/usr/bin/env bash
# Read-only map of an account's entry points and what sits behind them. Only describe/list/get calls,
# only through the account-guarded wrappers. Prints one section per service; exit 1 if any call failed
# (an unreadable section is never reported as "empty").
#
#   inventory.sh [A|B]      default A. B needs ENABLE_ACCOUNT_B=true.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: inventory.sh [A|B]
Lists, read-only: caller identity, VPCs, internet gateways, NAT gateways, Elastic IPs, load balancers,
ECS clusters and services, CloudFront distributions, WAF web ACLs (regional and CloudFront scope),
ACM certificates (ap-southeast-1 and us-east-1), Route 53 hosted zones, S3 buckets, ECR repositories,
log groups with retention. Exit 1 if any call failed.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
which=${1:-A}
case "$which" in A|B) ;; *) usage >&2; exit 2 ;; esac
[ $# -le 1 ] || { usage >&2; exit 2; }

load_env
lab_clean_env
require_region
require_account "$which"

FAILED=0
# q REGIONSCOPE service verb args... : REGIONSCOPE is "r" (ap-southeast-1) or "g" (us-east-1)
q() {
  local scope=$1; shift
  if [ "$which" = A ]; then
    if [ "$scope" = g ]; then aws_use1 "$@"; else aws_a "$@"; fi
  else
    if [ "$scope" = g ]; then aws_b_use1 "$@"; else aws_b "$@"; fi
  fi
}
section() { echo; echo "== $1"; }
run() { # run TITLE SCOPE service verb args... ; prints "(none)" for an empty answer
  local title=$1 out rc=0; shift
  section "$title"
  out=$(q "$@" 2>&1) || rc=$?
  if [ "$rc" -ne 0 ]; then echo "  COULD NOT READ: $out"; FAILED=$((FAILED+1)); return 0; fi
  if [ -z "$out" ] || [ "$out" = None ]; then echo "  (none)"; else printf '%s\n' "$out" | sed 's/^/  /'; fi
}

section "caller"
id=$(q r sts get-caller-identity --query '[Account,Arn]' --output text 2>&1) || { echo "  COULD NOT READ: $id"; exit 1; }
echo "  $id"

run "VPCs (id, cidr, name)"                          r ec2 describe-vpcs --query 'Vpcs[].[VpcId,CidrBlock,Tags[?Key==`Name`]|[0].Value]' --output text
run "internet gateways (id, attached VPC)"           r ec2 describe-internet-gateways --query 'InternetGateways[].[InternetGatewayId,Attachments[0].VpcId]' --output text
run "NAT gateways (id, state) - billed hourly"       r ec2 describe-nat-gateways --query 'NatGateways[?State!=`deleted`].[NatGatewayId,State]' --output text
run "Elastic IPs (public ip, attached to)"           r ec2 describe-addresses --query 'Addresses[].[PublicIp,AssociationId]' --output text
run "load balancers (name, scheme, type, dns)"       r elbv2 describe-load-balancers --query 'LoadBalancers[].[LoadBalancerName,Scheme,Type,DNSName]' --output text
run "ECS clusters"                                   r ecs list-clusters --query 'clusterArns' --output text
clusters=$(q r ecs list-clusters --query 'clusterArns[]' --output text 2>/dev/null) || clusters=
for c in $clusters; do
  [ "$c" = None ] && continue
  run "ECS services in ${c##*/}"                     r ecs list-services --cluster "$c" --query 'serviceArns' --output text
done
run "CloudFront distributions (id, domain, aliases)" g cloudfront list-distributions --query 'DistributionList.Items[].[Id,DomainName,Aliases.Items[0]]' --output text
run "WAF web ACLs, regional"                         r wafv2 list-web-acls --scope REGIONAL --query 'WebACLs[].[Name,Id]' --output text
run "WAF web ACLs, CloudFront scope (us-east-1)"     g wafv2 list-web-acls --scope CLOUDFRONT --query 'WebACLs[].[Name,Id]' --output text
run "ACM certificates, ap-southeast-1"               r acm list-certificates --query 'CertificateSummaryList[].[DomainName,Status]' --output text
run "ACM certificates, us-east-1"                    g acm list-certificates --query 'CertificateSummaryList[].[DomainName,Status]' --output text
run "Route 53 hosted zones (name, private?)"         r route53 list-hosted-zones --query 'HostedZones[].[Name,Config.PrivateZone]' --output text
run "S3 buckets"                                     r s3api list-buckets --query 'Buckets[].Name' --output text
run "ECR repositories"                               r ecr describe-repositories --query 'repositories[].repositoryName' --output text
run "log groups (name, retention days)"              r logs describe-log-groups --query 'logGroups[].[logGroupName,retentionInDays]' --output text

echo
if [ "$FAILED" -gt 0 ]; then echo "inventory: $FAILED section(s) could not be read; this map is INCOMPLETE."; exit 1; fi
echo "inventory: all sections read."
