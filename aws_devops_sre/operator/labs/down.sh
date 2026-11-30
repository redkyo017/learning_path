#!/usr/bin/env bash
# Tear the labs down in the only order that works:
#     xacct destroy -> partner (Day 9 capstone) destroy -> edge origin_mode=none, enable_waf=false (apply; the
#     distribution stays, the web ACL goes) -> service destroy
#     with --all, then:  edge destroy -> base destroy
# The order is the same with and without a domain: the VPC origin and the service listener's
# certificate must go before the ALB and before the edge certificates.
# Safe to rerun: a layer with no state is "already down". It never changes lab.env; account B
# resources are destroyed while ENABLE_ACCOUNT_B is still true. Run ./verify-teardown.sh afterwards.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=lib/days.sh
. "$HERE/lib/days.sh"

usage() {
  cat <<'EOT'
usage: down.sh [--all]
  (no flag)  remove xacct and the partner capstone, put edge on origin_mode=none with the web ACL off, remove
             service. Base and edge stay.
  --all      also remove edge and base (everything the labs built)
Asks once. Safe to rerun after an interruption.
EOT
}
all=0
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  --all) all=1; shift ;;
esac
[ $# -eq 0 ] || { usage >&2; exit 2; }

load_env
lab_clean_env
# a fault drill leaves STATE_DIR/hold.json; never name the fault or the side here.
if [ -e "$STATE_DIR/hold.json" ] || [ -L "$STATE_DIR/hold.json" ]; then
  warn "a fault drill is active: run ./fault.sh restore first."
  confirm "Continue anyway?" || die "not confirmed; nothing was changed."
fi
require_region
require_account A
[ "$ENABLE_ACCOUNT_B" != true ] || require_account B
OUT_DIR=$(lab_out_dir) || exit 1
trap lab_unlock EXIT
lab_lock "$OUT_DIR" "down.sh"
held=$(capstone_held) || exit 1
[ -z "$held" ] || die "your Day 9 stack still holds resources ($held in $(capstone_work_dir)). down.sh does not remove your own roots and would take base or the partner away under them. Run  export LAYERS_DIR=\"$(capstone_work_dir)\"  and follow steps 1 to 3 of capstone/teardown.md, then unset LAYERS_DIR and rerun. Nothing was destroyed."
problem=$(identity_problem "$OUT_DIR") || exit 1
[ -z "$problem" ] || die "$problem Nothing was destroyed."

have_x=0; have_p=0; have_e=0; have_s=0; have_b=0
if layer_has_state xacct; then have_x=1; fi
if layer_has_state partner; then have_p=1; fi
if layer_has_state edge; then have_e=1; fi
if layer_has_state service; then have_s=1; fi
if [ "$all" = 1 ] && layer_has_state base; then have_b=1; fi
# Refuse before touching anything if ENABLE_ACCOUNT_B=false would strand B resources.
if [ "$have_x" = 1 ]; then check_b_flag xacct; fi
if [ "$have_p" = 1 ]; then check_b_flag partner; fi
if [ "$have_s" = 1 ]; then check_b_flag service; fi
if [ "$all" = 1 ] && [ "$have_b" = 1 ]; then check_b_flag base; fi

list=
[ "$have_x" = 0 ] || list="$list xacct (destroy)"
[ "$have_p" = 0 ] || list="$list; partner capstone (destroy)"
# with --all and no service, edge is destroyed anyway: do not rebuild it with an apply first (it may be half gone)
do_edge_none=$have_e
if [ "$all" = 1 ] && [ "$have_s" = 0 ]; then do_edge_none=0; fi
[ "$do_edge_none" = 0 ] || list="$list; edge (origin_mode=none, WAF web ACL removed, distribution kept)"
[ "$have_s" = 0 ] || list="$list; service (destroy)"
if [ "$all" = 1 ]; then
  [ "$have_e" = 0 ] || list="$list; edge (destroy)"
  [ "$have_b" = 0 ] || list="$list; base (destroy)"
fi
if [ -z "$list" ]; then
  ok "already down: nothing to destroy$([ "$all" = 1 ] || echo ' (without --all base and edge are kept)')"
  exit 0
fi
echo "This will, in this order:${list#;}"
[ "$ENABLE_ACCOUNT_B" != true ] || echo "Account B resources are destroyed too; ENABLE_ACCOUNT_B stays true in lab.env."
confirm "Destroy the layers listed above ($(lab_accounts))?" || die "not confirmed; nothing was destroyed."
trap 'echo >&2; echo "Interrupted. Rerun ./down.sh$([ "$all" = 1 ] && echo " --all") to finish; it is safe to repeat." >&2; exit 130' INT TERM HUP

step() { # step DESCRIPTION tf.sh-args... ; stops at the first failure
  local d=$1; shift
  echo; echo "=== $d ==="
  "$HERE/tf.sh" "$@" || die "$d failed.$([ "$d" != 'service: destroy' ] || echo ' If it waits on the ECS service: a deployment may be stuck; stop it first (aws ecs stop-service-deployment, Day 3).') Nothing later was run. Fix the error and rerun ./down.sh$([ "$all" = 1 ] && echo " --all")."
}

if [ "$have_x" = 1 ]; then step "xacct: destroy" xacct destroy -auto-approve -input=false; else echo "xacct: already down"; fi
if [ "$have_p" = 1 ]; then step "partner: destroy" partner destroy -auto-approve -input=false; else echo "partner: already down"; fi
if [ "$do_edge_none" = 1 ]; then step "edge: origin_mode=none" edge apply -auto-approve -input=false -var origin_mode=none -var enable_waf=false
elif [ "$have_e" = 1 ]; then echo "edge: not changed first (it is destroyed below)"; else echo "edge: already down"; fi
if [ "$have_s" = 1 ]; then step "service: destroy" service destroy -auto-approve -input=false; else echo "service: already down"; fi
if [ "$all" = 1 ]; then
  if [ "$have_e" = 1 ]; then step "edge: destroy" edge destroy -auto-approve -input=false; fi
  if [ "$have_b" = 1 ]; then step "base: destroy" base destroy -auto-approve -input=false; else echo "base: already down"; fi
fi
if [ "$all" = 1 ]; then rm -f "$OUT_DIR/day"; fi
echo; ok "down finished. Now run ./verify-teardown.sh$([ "$all" = 1 ] || echo ' --allow-edge')"
