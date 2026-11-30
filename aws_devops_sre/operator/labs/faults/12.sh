#!/usr/bin/env bash
# DAYS: 7-9
# SIDE: B
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="Allow a minute."
f_init() {
  S1=$(tgt t12a "the base layer with account B on (Day 1: ./up.sh day1)") || exit 1
  S2=$(tgt t12b "the base layer (Day 1: ./up.sh day1)") || exit 1
  S3=$(tgt t12c "the cross-account layer (Day 7: ./up.sh day7)") || exit 1
  case "$S3" in peering|tgw) ;; *) die "the cross-account layer is not in the state this needs (Day 7). Nothing was changed." ;; esac
}
f_locate() {
  local h cur
  h=$(jq -nc --arg r "$S1" --arg d "$S2" '{rt:$r,dest:$d}')
  cur=$(f_read "$h") || die "the expected object was not found. Nothing was changed."
  printf '%s' "$cur" | jq -e '.peering != null or .tgw != null' > /dev/null || die "the expected object was not found. Nothing was changed."
  printf '%s\n' "$h"
}
f_names() {
  fl_call b ec2 describe-route-tables --route-table-ids "$(printf '%s' "$1" | jq -r .rt)" --output json || return $?
  printf '%s\n' "$FL_OUT" | jq -r '.RouteTables[0].Tags // [] | map(select(.Key == "Name").Value) | .[]'
}
f_read() {
  fl_call b ec2 describe-route-tables --route-table-ids "$(printf '%s' "$1" | jq -r .rt)" --output json || return $?
  printf '%s' "$FL_OUT" | jq -c --arg d "$(printf '%s' "$1" | jq -r .dest)" '[.RouteTables[0].Routes[] | select(.DestinationCidrBlock == $d)][0] // {} | {peering: (.VpcPeeringConnectionId // null), tgw: (.TransitGatewayId // null)}'
}
f_put() {
  local rt d p t cur present
  rt=$(printf '%s' "$1" | jq -r .rt); d=$(printf '%s' "$1" | jq -r .dest)
  p=$(printf '%s' "$2" | jq -r '.peering // empty'); t=$(printf '%s' "$2" | jq -r '.tgw // empty')
  cur=$(f_read "$1") || return 1
  present=$(printf '%s' "$cur" | jq -r '(.peering != null or .tgw != null)')
  if [ -z "$p" ] && [ -z "$t" ]; then
    [ "$present" = false ] || aws_b ec2 delete-route --route-table-id "$rt" --destination-cidr-block "$d" --output json > /dev/null
  elif [ -n "$p" ]; then
    if [ "$present" = true ]; then aws_b ec2 replace-route --route-table-id "$rt" --destination-cidr-block "$d" --vpc-peering-connection-id "$p" --output json > /dev/null
    else aws_b ec2 create-route --route-table-id "$rt" --destination-cidr-block "$d" --vpc-peering-connection-id "$p" --output json > /dev/null; fi
  else
    if [ "$present" = true ]; then aws_b ec2 replace-route --route-table-id "$rt" --destination-cidr-block "$d" --transit-gateway-id "$t" --output json > /dev/null
    else aws_b ec2 create-route --route-table-id "$rt" --destination-cidr-block "$d" --transit-gateway-id "$t" --output json > /dev/null; fi
  fi
}
f_make() { printf '%s' "$1" | jq -c '.peering = null | .tgw = null'; }
fault_main "$@"
