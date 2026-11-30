#!/usr/bin/env bash
# DAYS: 2-6
# SIDE: A
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="A new deployment starts; allow several minutes (check)."
ENVF='(. as $e | (($e | map(select(.name == "PORT").value) | first) // "8080") as $p | $e | map(if .name == "TARGETS" then .value = (.value | split(",") | map(if startswith("self=") then "self=http://127.0.0.1:" + $p + "/slow?ms=8000" else . end) | join(",")) else . end))'
f_init() {
  S1=$(tgt t05a "the service layer (Day 2: ./up.sh day2)") || exit 1
  S2=$(tgt t05b "the service layer (Day 2: ./up.sh day2)") || exit 1
}
f_locate() { jq -nc --arg c "$S1" --arg s "$S2" '{c:$c,s:$s}'; }
f_names() { fl_ecs_names "$1"; }
f_read() { fl_ecs_read "$1"; }
f_put() { fl_ecs_put "$1" "$2"; }
f_make() {
  local arn
  arn=$(fl_td_clone "$(printf '%s' "$1" | jq -r .td)" "$ENVF") || return 1
  jq -nc --arg t "$arn" '{td:$t}'
}
fault_main "$@"
