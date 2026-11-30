#!/usr/bin/env bash
# DAYS: 8-9
# SIDE: AB
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="Allow a minute or two."
F_TRIES=40
f_init() {
  S1=$(tgt t14a "the cross-account layer (Day 8: ./up.sh day8)") || exit 1
  S2=$(tgt t14b "the cross-account layer (Day 8: ./up.sh day8)") || exit 1
  [ "$S2" = privatelink ] || die "the cross-account layer is not in the state this needs (Day 8). Nothing was changed."
}
f_locate() {
  local sn sid
  fl_call a ec2 describe-vpc-endpoints --vpc-endpoint-ids "$S1" --output json || die "the expected object was not found. Nothing was changed."
  sn=$(printf '%s' "$FL_OUT" | jq -r '.VpcEndpoints[0].ServiceName // empty') || return 1
  [ -n "$sn" ] || die "the expected object was not found. Nothing was changed."
  fl_call b ec2 describe-vpc-endpoint-service-configurations --filters "Name=service-name,Values=$sn" --output json || die "the expected object was not found. Nothing was changed."
  sid=$(printf '%s' "$FL_OUT" | jq -r '.ServiceConfigurations[0].ServiceId // empty') || return 1
  [ -n "$sid" ] || die "the expected object was not found. Nothing was changed."
  jq -nc --arg s "$sid" --arg e "$S1" '{svc:$s,ep:$e}'
}
f_names() {
  fl_call a ec2 describe-vpc-endpoints --vpc-endpoint-ids "$(printf '%s' "$1" | jq -r .ep)" --output json || return $?
  printf '%s\n' "$FL_OUT" | jq -r '.VpcEndpoints[0].Tags // [] | map(select(.Key == "Name").Value) | .[]'
}
f_read() {
  local e r
  e=$(printf '%s' "$1" | jq -r .ep)
  fl_call b ec2 describe-vpc-endpoint-connections --filters "Name=service-id,Values=$(printf '%s' "$1" | jq -r .svc)" --output json || return $?
  r=$(printf '%s' "$FL_OUT" | jq -c --arg e "$e" '[.VpcEndpointConnections[] | select(.VpcEndpointId == $e)][0] // empty | {state: (.VpcEndpointState | ascii_downcase)}') || return 1
  [ -n "$r" ] || return 3
  printf '%s\n' "$r"
}
f_put() {
  local s e st
  s=$(printf '%s' "$1" | jq -r .svc); e=$(printf '%s' "$1" | jq -r .ep); st=$(printf '%s' "$2" | jq -r .state)
  if [ "$st" = rejected ]; then aws_b ec2 reject-vpc-endpoint-connections --service-id "$s" --vpc-endpoint-ids "$e" --output json > /dev/null
  else aws_b ec2 accept-vpc-endpoint-connections --service-id "$s" --vpc-endpoint-ids "$e" --output json > /dev/null; fi
}
f_make() { printf '%s' "$1" | jq -c '.state = "rejected"'; }
fault_main "$@"
