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
  S1=$(tgt t13a "the service layer with account B on (Day 2: ./up.sh day2)") || exit 1
  S2=$(tgt t13b "the cross-account layer (Day 7: ./up.sh day7)") || exit 1
}
f_locate() {
  local nlb id
  fl_call b ec2 describe-security-group-rules --filters "Name=group-id,Values=$S1" --output json || die "the expected object was not found. Nothing was changed."
  nlb=$(printf '%s' "$FL_OUT" | jq -r '[.SecurityGroupRules[] | select(.IsEgress == false and .FromPort == 8080 and .ReferencedGroupInfo.GroupId != null)][0].ReferencedGroupInfo.GroupId // empty') || return 1
  [ -n "$nlb" ] || die "the expected object was not found. Nothing was changed."
  fl_call b ec2 describe-security-group-rules --filters "Name=group-id,Values=$nlb" --output json || die "the expected object was not found. Nothing was changed."
  id=$(printf '%s' "$FL_OUT" | jq -r '[.SecurityGroupRules[] | select(.IsEgress == false and .FromPort == 80 and .CidrIpv4 != null)][0].SecurityGroupRuleId // empty') || return 1
  [ -n "$id" ] || die "the expected object was not found (Day 7, sg_mode cidr). Nothing was changed."
  jq -nc --arg g "$nlb" --arg r "$id" '{group:$g,rule:$r}'
}
f_names() { fl_sg_name b "$(printf '%s' "$1" | jq -r .group)"; }
f_read() { fl_sgr_read b "$1"; }
f_put() { fl_sgr_put b "$1" "$2"; }
f_extra() { fl_sgr_extra b "$1"; }
f_make() { printf '%s' "$1" | jq -c '.cidr = "192.0.2.0/24"'; }
fault_main "$@"
