#!/usr/bin/env bash
# DAYS: 3-6
# SIDE: A
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="Takes effect when a task next starts."
PA=arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy
f_init() {
  S1=$(tgt t06a "the service layer (Day 2: ./up.sh day2)") || exit 1
  S2=$(tgt t06b "the service layer (Day 2: ./up.sh day2)") || exit 1
}
f_locate() {
  local td role
  fl_call a ecs describe-services --cluster "$S1" --services "$S2" --output json || die "the expected object was not found. Nothing was changed."
  td=$(printf '%s' "$FL_OUT" | jq -r '.services[0].taskDefinition // empty') || return 1
  [ -n "$td" ] || die "the expected object was not found. Nothing was changed."
  fl_call a ecs describe-task-definition --task-definition "$td" --output json || return 1
  role=$(printf '%s' "$FL_OUT" | jq -r '.taskDefinition.executionRoleArn // empty | split("/") | last') || return 1
  [ -n "$role" ] || die "the expected object was not found. Nothing was changed."
  fl_call a iam list-attached-role-policies --role-name "$role" --output json || die "the expected object was not found. Nothing was changed."
  printf '%s' "$FL_OUT" | jq -e --arg p "$PA" '.AttachedPolicies | map(.PolicyArn) | index($p)' > /dev/null || die "the expected object was not found. Nothing was changed."
  jq -nc --arg r "$role" --arg p "$PA" '{role:$r,pol:$p}'
}
f_names() { printf '%s\n' "$(printf '%s' "$1" | jq -r .role)"; }
f_read() {
  fl_call a iam list-attached-role-policies --role-name "$(printf '%s' "$1" | jq -r .role)" --output json || return $?
  printf '%s' "$FL_OUT" | jq -c --arg p "$(printf '%s' "$1" | jq -r .pol)" '{on: (.AttachedPolicies | map(.PolicyArn) | index($p) != null)}'
}
f_put() {
  local role pol on
  role=$(printf '%s' "$1" | jq -r .role); pol=$(printf '%s' "$1" | jq -r .pol); on=$(printf '%s' "$2" | jq -r .on)
  if [ "$on" = true ]; then aws_a iam attach-role-policy --role-name "$role" --policy-arn "$pol" --output json > /dev/null
  else aws_a iam detach-role-policy --role-name "$role" --policy-arn "$pol" --output json > /dev/null; fi
}
f_make() { printf '%s' "$1" | jq -c '.on = false'; }
fault_main "$@"
