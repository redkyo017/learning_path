#!/usr/bin/env bash
# Day 8 read-only helper for PrivateLink and VPC Lattice, in both accounts. Describe/get/list calls only.
# It changes nothing in AWS. It needs account B (ENABLE_ACCOUNT_B=true).
#
#   pl-probe.sh azids       AZ name -> AZ ID in A and in B (endpoints can only use AZs the provider serves; compare IDs)
#   pl-probe.sh services    endpoint services in B and in A: name, state, acceptance required, AZs, allowed principals
#   pl-probe.sh conns       connection requests the providers received: endpoint id, owner, state (the CLI example prints pendingAcceptance, the page's Output section lists PascalCase; the console says Pending acceptance, Available, Rejected)
#   pl-probe.sh endpoints   interface and resource endpoints in A and in B: state, service, subnets
#   pl-probe.sh nlb         target health of the NLB target group that points at the ALB (account A)
#   pl-probe.sh lattice     resource gateways and resource configurations in B, RAM invitations seen from A
#
# Exit codes: 0 = printed, 1 = could not check (never printed as fine), 2 = usage.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: pl-probe.sh azids | services | conns | endpoints | nlb | lattice
Read-only. Run from aws_devops_sre/operator/labs. Needs account B and ./up.sh day8 with a Day 8 toggle on.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -eq 1 ] || { usage >&2; exit 2; }
cmd=$1
case "$cmd" in azids|services|conns|endpoints|nlb|lattice) ;; *) usage >&2; exit 2 ;; esac

load_env
lab_clean_env
[ "$ENABLE_ACCOUNT_B" = true ] || die "pl-probe.sh needs account B: ENABLE_ACCOUNT_B=true in lab.env."
require_region
require_account A
require_account B

case "$cmd" in
  azids)
    echo "== A: zone name, zone ID"
    aws_a ec2 describe-availability-zones --output text --query 'AvailabilityZones[].[ZoneName,ZoneId]' || exit 1
    echo "== B: zone name, zone ID"
    aws_b ec2 describe-availability-zones --output text --query 'AvailabilityZones[].[ZoneName,ZoneId]' || exit 1
    echo "The same zone name can be a different zone in each account. Endpoints and services are matched by the ID column."
    ;;

  services)
    for w in b a; do
      echo "== endpoint services owned by account ${w}: id, name, state, acceptance required, AZ names"
      if [ "$w" = b ]; then
        ids=$(aws_b ec2 describe-vpc-endpoint-service-configurations --output text --query 'ServiceConfigurations[].ServiceId') || exit 1
        aws_b ec2 describe-vpc-endpoint-service-configurations --output text \
          --query 'ServiceConfigurations[].[ServiceId,ServiceName,ServiceState,AcceptanceRequired,AvailabilityZones]' || exit 1
      else
        ids=$(aws_a ec2 describe-vpc-endpoint-service-configurations --output text --query 'ServiceConfigurations[].ServiceId') || exit 1
        aws_a ec2 describe-vpc-endpoint-service-configurations --output text \
          --query 'ServiceConfigurations[].[ServiceId,ServiceName,ServiceState,AcceptanceRequired,AvailabilityZones]' || exit 1
      fi
      [ "$ids" != None ] || ids=
      for sid in $ids; do
        echo "  allowed principals of $sid:"
        if [ "$w" = b ]; then
          aws_b ec2 describe-vpc-endpoint-service-permissions --service-id "$sid" --output text --query 'AllowedPrincipals[].Principal' || exit 1
        else
          aws_a ec2 describe-vpc-endpoint-service-permissions --service-id "$sid" --output text --query 'AllowedPrincipals[].Principal' || exit 1
        fi
      done
    done
    ;;

  conns)
    for w in b a; do
      echo "== connection requests received by account ${w} as provider: service, endpoint, owner, state"
      if [ "$w" = b ]; then
        aws_b ec2 describe-vpc-endpoint-connections --output text \
          --query 'VpcEndpointConnections[].[ServiceId,VpcEndpointId,VpcEndpointOwner,VpcEndpointState]' || exit 1
      else
        aws_a ec2 describe-vpc-endpoint-connections --output text \
          --query 'VpcEndpointConnections[].[ServiceId,VpcEndpointId,VpcEndpointOwner,VpcEndpointState]' || exit 1
      fi
    done
    echo "pendingAcceptance (console: Pending acceptance) and rejected: the consumer's calls time out. Only the provider can accept."
    ;;

  endpoints)
    echo "== A: endpoint id, type, state, service name, subnets"
    aws_a ec2 describe-vpc-endpoints --output text \
      --query 'VpcEndpoints[].[VpcEndpointId,VpcEndpointType,State,ServiceName,SubnetIds]' || exit 1
    echo "== B: endpoint id, type, state, service name, subnets"
    aws_b ec2 describe-vpc-endpoints --output text \
      --query 'VpcEndpoints[].[VpcEndpointId,VpcEndpointType,State,ServiceName,SubnetIds]' || exit 1
    ;;

  nlb)
    tgs=$(aws_a elbv2 describe-target-groups --output text --query "TargetGroups[?TargetType=='alb'].TargetGroupArn") || exit 1
    if [ -z "$tgs" ] || [ "$tgs" = None ]; then echo "(no target group of type alb in account A: PrivateLink B to A is not up)"; exit 0; fi
    for tg in $tgs; do
      echo "== $tg"
      aws_a elbv2 describe-target-health --target-group-arn "$tg" --output text \
        --query 'TargetHealthDescriptions[].[Target.Id,Target.Port,TargetHealth.State,TargetHealth.Reason]' || exit 1
    done
    ;;

  lattice)
    echo "== B: resource gateways"
    aws_b vpc-lattice list-resource-gateways --output json || exit 1
    echo "== B: resource configurations"
    aws_b vpc-lattice list-resource-configurations --output json || exit 1
    echo "== A: RAM invitations (a Lattice share expires after 12 hours if not accepted)"
    aws_a ram get-resource-share-invitations --output text \
      --query 'resourceShareInvitations[].[resourceShareName,status,senderAccountId]' || exit 1
    ;;
esac
