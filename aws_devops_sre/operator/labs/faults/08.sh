#!/usr/bin/env bash
# DAYS: 4-6
# SIDE: A
# NEEDS: domain
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="CloudFront deploys changes in minutes (check)."
f_init() { S1=$(tgt t08a "the edge layer (Day 4: ./up.sh day4)") || exit 1; }
f_locate() { jq -nc --arg d "$S1" '{dist:$d}'; }
f_names() { fl_cf_names "$1"; }
f_read() { fl_cf_read "$1" OriginRequestPolicyId; }
f_put() { fl_cf_put "$1" OriginRequestPolicyId "$2"; }
f_extra() { fl_cf_extra "$1"; }
f_make() { printf '%s' "$1" | jq -c '.v = "216adef6-5c7f-47e4-b989-5492eafa07d3"'; }
fault_main "$@"
