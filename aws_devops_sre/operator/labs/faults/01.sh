#!/usr/bin/env bash
# DAYS: 2-6
# SIDE: A
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="Allow a minute."
f_init() {
  S1=$(tgt t01a "the service layer (Day 2: ./up.sh day2)") || exit 1
  S2=$(tgt t01b "the service layer (Day 2: ./up.sh day2)") || exit 1
}
f_locate() {
  local id
  fl_call a ec2 describe-security-group-rules --filters "Name=group-id,Values=$S1" --output json || die "the expected object was not found. Nothing was changed."
  id=$(printf '%s' "$FL_OUT" | jq -r --arg a "$S2" '[.SecurityGroupRules[] | select(.IsEgress == false and .FromPort == 8080 and .ToPort == 8080 and .ReferencedGroupInfo.GroupId == $a)][0].SecurityGroupRuleId // empty') || return 1
  [ -n "$id" ] || die "the expected object was not found. Nothing was changed."
  jq -nc --arg g "$S1" --arg r "$id" '{group:$g,rule:$r}'
}
f_names() { fl_sg_name a "$(printf '%s' "$1" | jq -r .group)"; }
f_read() { fl_sgr_read a "$1"; }
f_put() { fl_sgr_put a "$1" "$2"; }
f_extra() { fl_sgr_extra a "$1"; }
f_make() { printf '%s' "$1" | jq -c '.f = 8081 | .t = 8081'; }
fault_main "$@"
