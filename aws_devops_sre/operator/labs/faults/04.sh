#!/usr/bin/env bash
# DAYS: 2-6
# SIDE: A
# NEEDS: manual
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="A new deployment starts; allow several minutes (check)."
ENVF='(map(select(.name != "KEEPALIVE_SECONDS")) + [{name: "KEEPALIVE_SECONDS", value: "2"}])'
f_init() {
  S1=$(tgt t04a "the service layer (Day 2: ./up.sh day2)") || exit 1
  S2=$(tgt t04b "the service layer (Day 2: ./up.sh day2)") || exit 1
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
