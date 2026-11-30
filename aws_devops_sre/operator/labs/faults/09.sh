#!/usr/bin/env bash
# DAYS: 4-6
# SIDE: A
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="CloudFront deploys changes in minutes (check)."
f_init() { S1=$(tgt t09a "the edge layer (Day 4: ./up.sh day4)") || exit 1; }
f_locate() { jq -nc --arg d "$S1" '{dist:$d}'; }
f_names() { fl_cf_names "$1"; }
f_read() { fl_cf_read "$1" CachePolicyId; }
f_put() { fl_cf_put "$1" CachePolicyId "$2"; }
f_extra() { fl_cf_extra "$1"; }
f_make() { printf '%s' "$1" | jq -c '.v = "658327ea-f89d-4fab-a63d-7e88639e58f6"'; }
fault_main "$@"
