#!/usr/bin/env bash
# DAYS: 3-6
# SIDE: A
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="The new limits apply at once."
DIM=ecs:service:DesiredCount
f_init() { S1=$(tgt t07a "the service layer with scaling on (Day 3: put scaling_mode in labs/out/service.local.tfvars, then ./up.sh day3)") || exit 1; }
f_locate() {
  fl_call a application-autoscaling describe-scalable-targets --service-namespace ecs --scalable-dimension "$DIM" --resource-ids "$S1" --output json || return 1
  printf '%s' "$FL_OUT" | jq -e '.ScalableTargets[0] | select(.MinCapacity < .MaxCapacity)' > /dev/null || die "the expected object was not found or has nothing to change. Nothing was changed."
  jq -nc --arg r "$S1" '{res:$r}'
}
f_names() { printf '%s' "$1" | jq -r '.res | split("/") | .[1:] | .[]'; }
f_read() {
  local id r
  id=$(printf '%s' "$1" | jq -r .res)
  fl_call a application-autoscaling describe-scalable-targets --service-namespace ecs --scalable-dimension "$DIM" --resource-ids "$id" --output json || return $?
  r=$(printf '%s' "$FL_OUT" | jq -c '.ScalableTargets[0] // empty | {min: .MinCapacity, max: .MaxCapacity}') || return 1
  [ -n "$r" ] || return 3
  printf '%s\n' "$r"
}
f_put() {
  local id a b
  id=$(printf '%s' "$1" | jq -r .res); a=$(printf '%s' "$2" | jq -r .min); b=$(printf '%s' "$2" | jq -r .max)
  # never creates: the target must still exist when this runs
  f_read "$1" > /dev/null || return 1
  aws_a application-autoscaling register-scalable-target --service-namespace ecs --scalable-dimension "$DIM" --resource-id "$id" --min-capacity "$a" --max-capacity "$b" --output json > /dev/null
}
f_make() { printf '%s' "$1" | jq -c '.max = .min'; }
fault_main "$@"
