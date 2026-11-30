#!/usr/bin/env bash
# Day 7 read-only helper: the cross-account debugging ladder, one rung per command. Describe/get/list calls only.
# It changes nothing in AWS. It needs account B (ENABLE_ACCOUNT_B=true) and the layers from ./up.sh day7.
#
#   ladder.sh outputs   before the ladder: what the xacct layer says is on (connection type, id, the two friendly URLs)
#   ladder.sh conn      rung 2 (sharing/acceptance): peering state, or TGW attachments, route-table associations, propagations and the routes themselves, and the RAM invitation seen from B
#   ladder.sh az        rung 2 (sharing/acceptance): AZ names and AZ IDs of A's private subnets and B's subnets (names differ per account, IDs do not)
#   ladder.sh dns       rung 3 (DNS): the CNAME records of the private zone <prefix>.internal in A and in B
#   ladder.sh routes    rungs 4 and 5 (route, return route): does every route table hold an ACTIVE route to the CURRENT connection (forward in A, return in B)?
#   ladder.sh sg        rung 6 (SG/NACL): ingress rules of the ALB SG (A) and the partner NLB SG (B), and every NACL entry (both directions, ports) of A's public and private subnets and B's subnets
#   ladder.sh refs      rung 6 (SG): describe-security-group-references on the two groups the A<->B rules name (task group in A, partner group in B); peering or transit gateway
#
# Exit codes: 0 = printed (and for `routes`: every route present, active and pointing at the current connection), 3 = `routes` found a missing, dead or stale route (or `conn` found a VPC range absent from the transit gateway routes), 1 = could not check
# (never printed as "fine"), 2 = usage.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: ladder.sh outputs | conn | az | dns | routes | sg | refs
Read-only. Run from aws_devops_sre/operator/labs. Needs account B and ./up.sh day7 (plus a toggle on for conn, dns, routes, sg, refs).
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -eq 1 ] || { usage >&2; exit 2; }
cmd=$1
case "$cmd" in outputs|conn|az|dns|routes|sg|refs) ;; *) usage >&2; exit 2 ;; esac

load_env
lab_clean_env
[ "$ENABLE_ACCOUNT_B" = true ] || die "ladder.sh needs account B: ENABLE_ACCOUNT_B=true in lab.env."
require_region
require_account A
require_account B

out_of() { # out_of LAYER NAME -> value; dies when null (the layer or the toggle is not there)
  local v
  v=$(tf_out "$1" "$2") || exit 1
  [ "$v" != null ] || die "$1 output '$2' is null: the layer is not applied, or no connection toggle is on. Run ./up.sh day7 and turn one toggle on (Day 7 lab, step 3)."
  printf '%s' "$v"
}

show() { # show LABEL TEXT: print TEXT; an empty answer (or the CLI's text "None") is a failure to check, never "fine"
  case "$2" in
    ''|None) echo "COULD NOT READ: $1 returned nothing. The object is missing, or this account cannot see it. Not reported as fine." >&2; exit 1 ;;
  esac
  printf '%s\n' "$2"
}

# tgw_routes TABLE: the routes of one transit gateway route table; both VPC ranges must be there, active. For an identical or
# overlapping VPC, AWS says the routes of the newly attached VPC are not propagated and the first VPC's route stays (attachments
# page): the range can still be listed, active, through the FIRST attachment. The evidence is the attachment column: the newly
# attached VPC's attachment has no row here, although the propagations list names it.
tgw_routes() {
  local tr=$1 x c miss=0
  x=$(aws_a ec2 search-transit-gateway-routes --transit-gateway-route-table-id "$tr" --filters "Name=type,Values=static,propagated" --output text \
    --query 'Routes[].[DestinationCidrBlock,Type,State,TransitGatewayAttachments[0].TransitGatewayAttachmentId]') || exit 1
  echo "  $tr routes (destination, type, state, attachment):"
  show "routes of $tr" "$x"
  for c in "$(out_of base vpc_a_cidr)" "$(out_of base vpc_b_cidr)"; do
    [ -n "$c" ] || exit 1
    if ! printf '%s\n' "$x" | /usr/bin/grep -q "^$c[[:space:]].*[[:space:]]active[[:space:]]"; then echo "  NOT PROPAGATED or not active: $c"; miss=1; fi
  done
  return $miss
}

conn_type() { # prints peering | tgw | privatelink | lattice
  out_of xacct connection_type
}

case "$cmd" in
  outputs)
    for k in connection_type connection_id a_to_b_url b_to_a_url; do
      v=$(tf_out xacct "$k") || exit 1
      if [ "$v" = null ]; then v="(null: no toggle is on)"; fi
      printf '%-16s %s\n' "$k" "$v"
    done
    ;;

  conn)
    t=$(conn_type) || exit 1
    id=$(out_of xacct connection_id) || exit 1
    echo "connection type: $t   id: $id"
    case "$t" in
      peering)
        q='VpcPeeringConnections[].[VpcPeeringConnectionId,Status.Code,RequesterVpcInfo.CidrBlock,AccepterVpcInfo.CidrBlock,AccepterVpcInfo.OwnerId]'
        echo "== as seen from A (requester)"
        r=$(aws_a ec2 describe-vpc-peering-connections --vpc-peering-connection-ids "$id" --output text --query "$q") || exit 1
        show "peering connection $id as seen from A" "$r"
        echo "== as seen from B (accepter)"
        r=$(aws_b ec2 describe-vpc-peering-connections --vpc-peering-connection-ids "$id" --output text --query "$q") || exit 1
        show "peering connection $id as seen from B" "$r"
        echo "States: pending-acceptance (B has not accepted), active, failed (overlap), expired, rejected."
        ;;
      tgw)
        q='TransitGatewayVpcAttachments[].[TransitGatewayAttachmentId,VpcOwnerId,VpcId,State]'
        echo "== attachments of the transit gateway, seen from A (the owner)"
        r=$(aws_a ec2 describe-transit-gateway-vpc-attachments --filters "Name=transit-gateway-id,Values=$id" --output text --query "$q") || exit 1
        show "attachments of $id seen from A" "$r"
        echo "== attachments seen from B (the VPC owner)"
        r=$(aws_b ec2 describe-transit-gateway-vpc-attachments --filters "Name=transit-gateway-id,Values=$id" --output text --query "$q") || exit 1
        show "attachments of $id seen from B" "$r"
        tgwmiss=0
        echo "== transit gateway route tables (A): which attachments are associated and propagated, and which routes result"
        r=$(aws_a ec2 describe-transit-gateway-route-tables --filters "Name=transit-gateway-id,Values=$id" --output text \
          --query 'TransitGatewayRouteTables[].TransitGatewayRouteTableId') || exit 1
        show "route tables of $id" "$r"
        for tr in $r; do
          echo "  $tr associations (attachment, resource, state):"
          x=$(aws_a ec2 get-transit-gateway-route-table-associations --transit-gateway-route-table-id "$tr" --output text \
            --query 'Associations[].[TransitGatewayAttachmentId,ResourceId,State]') || exit 1
          show "associations of $tr" "$x"
          echo "  $tr propagations (attachment, resource, state):"
          x=$(aws_a ec2 get-transit-gateway-route-table-propagations --transit-gateway-route-table-id "$tr" --output text \
            --query 'TransitGatewayRouteTablePropagations[].[TransitGatewayAttachmentId,ResourceId,State]') || exit 1
          show "propagations of $tr" "$x"
          tgw_routes "$tr" || tgwmiss=1
        done
        echo "== RAM invitations seen from B (the sharing step: PENDING until B accepts, then ACCEPTED)"
        r=$(aws_b ram get-resource-share-invitations --output text \
          --query 'resourceShareInvitations[].[resourceShareName,status,senderAccountId]') || exit 1
        show "RAM invitations seen from B" "$r"
        echo "States (attachment, API spelling): pendingAcceptance (A has not accepted the attachment), pending, available. A propagation row says the attachment feeds the table; only the routes list shows which ranges arrived. For an identical or overlapping VPC the routes of the newly attached one are not propagated and the first VPC's route stays: the range can still be listed as active, through the first attachment, so compare the attachment column of the routes with the propagations list; an attachment with no route row is the overlap."
        [ "$tgwmiss" = 0 ] || exit 3
        ;;
      *) echo "A $t connection is a Day 8 topic: use ./day08/pl-probe.sh." ;;
    esac
    ;;

  az)
    pa=$(out_of base private_subnet_ids) || exit 1
    sb=$(out_of base subnets_b) || exit 1
    ida=$(printf '%s' "$pa" | jq -er 'join(" ")') || die "could not read base output private_subnet_ids"
    idb=$(printf '%s' "$sb" | jq -er 'join(" ")') || die "could not read base output subnets_b"
    echo "== A: private subnets (AZ name, AZ ID)"
    # shellcheck disable=SC2086
    aws_a ec2 describe-subnets --subnet-ids $ida --output text \
      --query 'Subnets[].[SubnetId,AvailabilityZone,AvailabilityZoneId,CidrBlock]' || exit 1
    echo "== B: subnets (AZ name, AZ ID)"
    # shellcheck disable=SC2086
    aws_b ec2 describe-subnets --subnet-ids $idb --output text \
      --query 'Subnets[].[SubnetId,AvailabilityZone,AvailabilityZoneId,CidrBlock]' || exit 1
    echo "Compare the AZ ID column (apse1-azN). The same AZ name can be a different zone in each account."
    ;;

  dns)
    zname="$NAME_PREFIX.internal"
    for w in a b; do
      echo "== private zone $zname in account ${w}"
      if [ "$w" = a ]; then
        zid=$(aws_a route53 list-hosted-zones-by-name --dns-name "$zname" --output text --query "HostedZones[?Name=='$zname.'].Id") || exit 1
      else
        zid=$(aws_b route53 list-hosted-zones-by-name --dns-name "$zname" --output text --query "HostedZones[?Name=='$zname.'].Id") || exit 1
      fi
      # shellcheck disable=SC2086
      set -- $zid
      zid=${1:-}
      [ "$zid" != None ] || zid=
      if [ -z "$zid" ]; then echo "  (no zone: no toggle writes a friendly name in this account)"; continue; fi
      if [ "$w" = a ]; then
        aws_a route53 list-resource-record-sets --hosted-zone-id "$zid" --output text \
          --query "ResourceRecordSets[?Type=='CNAME'].[Name,TTL,ResourceRecords[0].Value]" || exit 1
      else
        aws_b route53 list-resource-record-sets --hosted-zone-id "$zid" --output text \
          --query "ResourceRecordSets[?Type=='CNAME'].[Name,TTL,ResourceRecords[0].Value]" || exit 1
      fi
    done
    echo "Expected for peering and TGW: partner in A, team in B. A name with no record answers NXDOMAIN."
    ;;

  routes)
    a_cidr=$(out_of base vpc_a_cidr) || exit 1
    b_cidr=$(out_of base vpc_b_cidr) || exit 1
    pub=$(out_of base rt_public_a_id) || exit 1
    priv=$(out_of base rt_private_a_ids) || exit 1
    rtb=$(out_of base rt_b_id) || exit 1
    cid=$(out_of xacct connection_id) || exit 1
    privs=$(printf '%s' "$priv" | jq -er 'join(" ")') || die "could not read base output rt_private_a_ids"
    bad=0
    # check_route WHO TABLE CIDR: a route counts only when it is active AND targets the current connection ($cid)
    check_route() {
      local who=$1 rt=$2 cidr=$3 r line t1 t2 st tgt good=0 note=
      if [ "$who" = a ]; then
        r=$(aws_a ec2 describe-route-tables --route-table-ids "$rt" --output text \
          --query "RouteTables[0].Routes[?DestinationCidrBlock=='$cidr'].[VpcPeeringConnectionId,TransitGatewayId,State]") || exit 1
      else
        r=$(aws_b ec2 describe-route-tables --route-table-ids "$rt" --output text \
          --query "RouteTables[0].Routes[?DestinationCidrBlock=='$cidr'].[VpcPeeringConnectionId,TransitGatewayId,State]") || exit 1
      fi
      if [ "$r" = None ]; then echo "COULD NOT READ: route table $rt was not found (the CLI printed None). Not reported as fine." >&2; exit 1; fi
      if [ -z "$r" ]; then echo "  $rt  MISSING"; bad=1; return 0; fi
      while IFS= read -r line; do
        [ -n "$line" ] || continue
        # shellcheck disable=SC2086
        set -- $line
        t1=${1:-None}; t2=${2:-None}; st=${3:-}
        tgt=$t1; [ "$tgt" != None ] || tgt=$t2
        if [ "$tgt" = "$cid" ] && [ "$st" = active ]; then good=1
        elif [ "$tgt" != "$cid" ]; then note="$note STALE (target $tgt, current connection is $cid)"
        else note="$note DEAD (state $st, target $tgt)"; fi
      done <<EOT
$r
EOT
      if [ "$good" = 1 ]; then echo "  $rt  $r"; else echo "  $rt  $r  <-$note"; bad=1; fi
    }
    echo "== forward: A route tables -> $b_cidr"
    for rt in $pub $privs; do check_route a "$rt" "$b_cidr"; done
    echo "== return: B route table -> $a_cidr"
    check_route b "$rtb" "$a_cidr"
    if [ "$bad" = 1 ]; then
      echo "NOT HEALTHY: a table has no route (MISSING), a route that is not active (DEAD, for example blackhole) or a route to a connection that is not the current one (STALE). Without a forward route the first packet is never sent; without a return route the first packet arrives but the answer has no way back, so the connection never completes and the application sees no request. Both look like a timeout from the caller."
      exit 3
    fi
    ok "every route table checked holds an active route to the current connection ($cid)"
    ;;

  sg)
    alb=$(out_of service alb_sg_id) || exit 1
    nlb=$(out_of service partner_nlb_sg_id) || exit 1
    echo "== A: ALB SG $alb ingress (protocol, from, to, source IPv4 CIDR, source IPv6 CIDR, prefix list, source group, source group account)"
    aws_a ec2 describe-security-group-rules --filters "Name=group-id,Values=$alb" --output text \
      --query 'SecurityGroupRules[?IsEgress==`false`].[IpProtocol,FromPort,ToPort,CidrIpv4,CidrIpv6,PrefixListId,ReferencedGroupInfo.GroupId,ReferencedGroupInfo.UserId]' || exit 1
    echo "== B: partner NLB SG $nlb ingress"
    aws_b ec2 describe-security-group-rules --filters "Name=group-id,Values=$nlb" --output text \
      --query 'SecurityGroupRules[?IsEgress==`false`].[IpProtocol,FromPort,ToPort,CidrIpv4,CidrIpv6,PrefixListId,ReferencedGroupInfo.GroupId,ReferencedGroupInfo.UserId]' || exit 1
    pu=$(out_of base public_subnet_ids) || exit 1
    pa=$(out_of base private_subnet_ids) || exit 1
    sb=$(out_of base subnets_b) || exit 1
    ida=$(jq -nr --argjson a "$pu" --argjson b "$pa" '($a + $b) | join(",")') || die "could not read base outputs public_subnet_ids / private_subnet_ids"
    idb=$(printf '%s' "$sb" | jq -er 'join(",")') || die "could not read base output subnets_b"
    echo "== A: network ACL entries on A's public (tasks run here) and private subnets: Egress (True = outbound), rule number, action, protocol (-1 = all), CIDR, port from, port to"
    r=$(aws_a ec2 describe-network-acls --filters "Name=association.subnet-id,Values=$ida" --output text \
      --query 'NetworkAcls[].Entries[].[Egress,RuleNumber,RuleAction,Protocol,CidrBlock,PortRange.From,PortRange.To]') || exit 1
    show "network ACLs of A's subnets" "$r"
    echo "== B: network ACL entries on B's subnets (same columns)"
    r=$(aws_b ec2 describe-network-acls --filters "Name=association.subnet-id,Values=$idb" --output text \
      --query 'NetworkAcls[].Entries[].[Egress,RuleNumber,RuleAction,Protocol,CidrBlock,PortRange.From,PortRange.To]') || exit 1
    show "network ACLs of B's subnets" "$r"
    echo "A network ACL is stateless: it needs a rule for the request in one direction and for the reply (ephemeral ports 1024-65535) in the other. The lowest rule number that matches wins; None in the port columns means all ports."
    echo "None is normal in the source columns you do not use: a rule names one of an IPv4 range, an IPv6 range, a prefix list or a group. An IPv6 or prefix-list source is not the peer VPC range."
    ;;

  refs)
    t=$(conn_type) || exit 1
    case "$t" in peering|tgw) ;; *) die "describe-security-group-references answers for peering and transit gateway only; the connection type is '$t'." ;; esac
    ta=$(out_of service task_sg_id) || exit 1
    pb=$(out_of service partner_sg_id) || exit 1
    echo "== A: who references A's task group $ta (the group B's partner NLB rule names)"
    aws_a ec2 describe-security-group-references --group-id "$ta" --output text \
      --query 'SecurityGroupReferenceSet[].[GroupId,ReferencingVpcId,VpcPeeringConnectionId,TransitGatewayId]' || exit 1
    echo "== B: who references B's partner group $pb (the group A's ALB rule names)"
    aws_b ec2 describe-security-group-references --group-id "$pb" --output text \
      --query 'SecurityGroupReferenceSet[].[GroupId,ReferencingVpcId,VpcPeeringConnectionId,TransitGatewayId]' || exit 1
    echo "Empty output with sg_mode=cidr is correct: nothing references a group. With sg_mode=reference expect one line each. Over a transit gateway a reference is an experiment here (check)."
    ;;
esac
