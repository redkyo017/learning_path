#!/usr/bin/env bash
# DAYS: 2-6
# SIDE: A
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="Allow a minute or two."
f_init() { S1=$(tgt t02a "the service layer (Day 2: ./up.sh day2)") || exit 1; }
f_locate() {
  local t
  fl_call a elbv2 describe-rules --rule-arns "$S1" --output json || die "the expected object was not found. Nothing was changed."
  t=$(printf '%s' "$FL_OUT" | jq -r '[.Rules[0].Actions[] | select(.Type == "forward") | (.ForwardConfig.TargetGroups // [{TargetGroupArn: .TargetGroupArn, Weight: 1}])[]] | max_by(.Weight) | .TargetGroupArn // empty') || return 1
  [ -n "$t" ] || die "the expected object was not found. Nothing was changed."
  jq -nc --arg t "$t" '{tg:$t}'
}
f_names() {
  fl_call a elbv2 describe-target-groups --target-group-arns "$(printf '%s' "$1" | jq -r .tg)" --output json || return $?
  printf '%s\n' "$FL_OUT" | jq -r '.TargetGroups[0].TargetGroupName // empty'
}
f_read() {
  fl_call a elbv2 describe-target-groups --target-group-arns "$(printf '%s' "$1" | jq -r .tg)" --output json || return $?
  printf '%s' "$FL_OUT" | jq -c '.TargetGroups[0] | {path: .HealthCheckPath}'
}
f_put() {
  local t p
  t=$(printf '%s' "$1" | jq -r .tg); p=$(printf '%s' "$2" | jq -r .path)
  aws_a elbv2 modify-target-group --target-group-arn "$t" --health-check-path "$p" --output json > /dev/null
}
f_make() { printf '%s' "$1" | jq -c '.path = "/health"'; }
fault_main "$@"
