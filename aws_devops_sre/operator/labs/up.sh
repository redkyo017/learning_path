#!/usr/bin/env bash
# Bring the labs to the target state of one day. Idempotent and resumable: every layer is planned
# again on each run, a layer that already matches is skipped, and an interrupted run is finished by
# running the same command again.
#
#   up.sh day1 .. day9
#
# Order: base -> (edge origin_mode=none, only when a domain's certificates do not exist yet or the ALB
# is about to be replaced) -> service -> edge -> xacct. You see each plan and confirm each apply.
# Before a service apply, when a service state exists, layers/service/check-live-blue.sh must pass.
# up.sh records the day in labs/out/day; per-day variables come from lib/days.sh and are applied by tf.sh
# (so a plain `tf.sh service plan` afterwards sees the same day). Terraform only runs through tf.sh.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=lib/days.sh
. "$HERE/lib/days.sh"

usage() {
  cat <<'EOT'
usage: up.sh dayN        (N = 1..9)
Brings the layers to the state that day needs, asking before every apply. Safe to rerun.
  day1 base               day2/3 + service         day4/5/6 + edge (day5: WAF in count mode)
  day7/8 internal ALB, edge none, xacct (need ENABLE_ACCOUNT_B=true)
  day9 base (+ capstone/partner when account B is enabled)
Service needs an image first: ./build-push.sh once base exists.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -eq 1 ] || { usage >&2; exit 2; }
day=$1
case "$day" in day[1-9]) ;; *) usage >&2; die "unknown day '$day' (day1 .. day9)" ;; esac

load_env
lab_clean_env
# a fault drill leaves STATE_DIR/hold.json; never name the fault or the side here.
if [ -e "$STATE_DIR/hold.json" ] || [ -L "$STATE_DIR/hold.json" ]; then
  warn "a fault drill is active: run ./fault.sh restore first."
  confirm "Continue anyway?" || die "not confirmed; nothing was changed."
fi
# Refuse what cannot work before any AWS call.
case "$day" in
  day7|day8) [ "$ENABLE_ACCOUNT_B" = true ] || die "$day needs account B: set ENABLE_ACCOUNT_B=true (and the B profile and id) in lab.env. Nothing was changed." ;;
esac
require_region
require_account A
[ "$ENABLE_ACCOUNT_B" != true ] || require_account B
capstone_guard
OUT_DIR=$(lab_out_dir) || exit 1

steps=$(day_steps "$day") || die "no target state for $day"
trap 'echo >&2; echo "Interrupted. State is safe: run  ./up.sh '"$day"'  again to resume." >&2; exit 130' INT TERM HUP

echo "Target state for $day:"
printf '%s\n' "$steps" | sed 's/^/  /'

created_plans=()
cleanup_plans() { local p; for p in ${created_plans[@]+"${created_plans[@]}"}; do rm -f "$p"; done; }
trap 'cleanup_plans; lab_unlock' EXIT   # the plans THIS run saved never outlive it (declined, failed, interrupted or done)
lab_lock "$OUT_DIR" "up.sh $day"   # two runs would share plan files: one could apply a plan the other showed

# --- up.sh decides ALB replacement / edge order from the DAY TABLE. A local tfvars file overrides the table
# in tf.sh, so it must not set the variables those decisions depend on. ---
for l in service edge; do
  lf=$OUT_DIR/$l.local.tfvars
  [ -f "$lf" ] || continue
  local_tfvars_refuse_comments "$lf"
  hit=$(/usr/bin/grep -nE '^[[:space:]]*(alb_internal|ingress_mode|origin_mode|cert_arn)[[:space:]]*=' "$lf" | sed -n 1p)
  [ -z "$hit" ] || die "$lf:${hit%%:*} sets '${hit#*:}': up.sh orders edge/service changes from the day table, so this value would replace the ALB (or move edge) behind its back. Remove that line and use the day table, or change it by hand with ./tf.sh after ./up.sh. Nothing was changed."
done

# current_alb_internal : true | false | none (no ALB). Missing outputs while the state still holds an ALB
# are refused: a failed destroy wipes the outputs but the ALB remains.
current_alb_internal() {
  local dns
  dns=$(tf_out service alb_dns_name) || exit 1
  if [ "$dns" = null ]; then
    if layer_has_type service aws_lb; then
      die "the service state holds an ALB but its outputs are missing (failed apply or destroy?), so up.sh cannot tell whether the ALB would be replaced. Refresh them:  ./tf.sh service apply -refresh-only  and rerun ./up.sh $day. Nothing was changed."
    fi
    echo none; return 0
  fi
  case "$dns" in internal-*) echo true ;; *) echo false ;; esac
}

# --- an ALB replacement must not run while xacct is attached (README xacct, Teardown) ---
svc_line=$(printf '%s\n' "$steps" | awk '$1 == "service"')
want_internal=false
case " $svc_line " in *" alb_internal=true "*) want_internal=true ;; esac
if layer_has_state xacct; then
  if [ -n "$svc_line" ] && layer_has_state service; then
    cur0=$(current_alb_internal) || exit 1
    if [ "$cur0" != none ] && [ "$cur0" != "$want_internal" ]; then
      die "$day replaces the ALB (internal=$want_internal) but the xacct layer still has resources attached to it, and an ALB registered in an NLB target group cannot be deleted. Remove xacct first:  ./tf.sh xacct destroy   (or ./down.sh), then rerun ./up.sh $day. Nothing was changed."
    fi
  fi
  case "$day" in day7|day8) ;; *) warn "the xacct layer still has resources (cross-account paths bill by the hour). $day does not use them: remove with  ./tf.sh xacct destroy  or ./down.sh" ;; esac
fi
printf '%s\n' "$day" > "$OUT_DIR/day" || die "cannot write $OUT_DIR/day"

edge_cert() { # cert_arn_regional of the edge layer, or empty
  local c
  layer_has_state edge || { printf ''; return 0; }
  c=$(tf_out edge cert_arn_regional) || exit 1
  [ "$c" != null ] || c=
  printf '%s' "$c"
}

check_image() {
  local tag url repo out
  [ -s "$OUT_DIR/image_tag" ] || die "no image tag: $OUT_DIR/image_tag is missing. Run ./build-push.sh first, then rerun up.sh $day."
  tag=$(sed -n 1p "$OUT_DIR/image_tag")
  url=$(tf_out base ecr_repo_url) || exit 1
  [ "$url" != null ] || die "base has no ecr_repo_url yet; apply base first."
  repo=${url#*/}
  out=$(aws_a ecr describe-images --repository-name "$repo" --image-ids "imageTag=$tag" --output json 2>&1) \
    || die "image tag '$tag' was not found in $repo ($out). Run ./build-push.sh, then rerun up.sh $day."
}

# run_step LAYER [-var k=v ...] : plan (saved), show, confirm, guard, apply that plan. Converged layers are skipped.
# Day variables are added by tf.sh from labs/out/day; the extra arguments here win.
run_step() {
  local layer=$1 rc plan sum; shift
  plan=$OUT_DIR/$layer.tfplan
  if [ "$layer" = partner ] && [ ! -d "$(layer_dir partner)" ]; then
    echo "Stopped after base: the Day 9 capstone stack $(layer_dir partner) does not exist yet." >&2
    echo "Create it first (it is part of the Day 9 lab), then rerun ./up.sh $day." >&2
    exit 1
  fi
  [ "$layer" != service ] || check_image
  created_plans+=("$plan")
  echo; echo "=== $layer: plan ==="
  "$HERE/tf.sh" "$layer" plan -input=false -detailed-exitcode -out="$plan" "$@"; rc=$?
  case $rc in
    0) rm -f "$plan"; ok "$layer already matches; nothing to apply"; return 0 ;;
    2) ;;
    *) die "plan of $layer failed (exit $rc). Nothing was applied to $layer; fix the error and rerun ./up.sh $day." ;;
  esac
  sum=$(cksum < "$plan") || die "cannot read $plan. Nothing was applied to $layer; rerun ./up.sh $day."
  confirm "Apply $layer as planned above ($(lab_accounts))?" || die "not confirmed; nothing applied to $layer. Rerun ./up.sh $day to resume."
  if [ "$layer" = service ] && layer_has_state service; then
    "$HERE/layers/service/check-live-blue.sh" || die "service guard failed: not applying the service layer. Fix what it says, then rerun ./up.sh $day."
  fi
  [ "$(cksum < "$plan" 2>/dev/null)" = "$sum" ] || die "$plan changed after it was shown (another terminal?). Nothing was applied to $layer; rerun ./up.sh $day."
  "$HERE/tf.sh" "$layer" apply -auto-approve -input=false "$plan" \
    || die "apply of $layer failed. The state is safe; fix the error and rerun ./up.sh $day to resume."
  rm -f "$plan"
  ok "$layer applied"
}

edge_line=$(printf '%s\n' "$steps" | awk '$1 == "edge"')

while IFS= read -r line <&3; do
  # shellcheck disable=SC2086
  set -- $line
  layer=$1; shift
  case "$layer" in
    service)
      want_internal=false
      for kv in "$@"; do [ "$kv" != alb_internal=true ] || want_internal=true; done
      need_none=0
      # (a) domain: the certificates the service listener needs live in the edge layer
      if [ -n "$DOMAIN_NAME" ] && [ -n "$edge_line" ] && case " $* " in *" cert_arn=@edge "*) true ;; *) false ;; esac; then
        c=$(edge_cert) || exit 1
        [ -n "$c" ] || need_none=1
      fi
      # (b) an ALB replacement is coming: edge must stop using the old ALB first
      if layer_has_state service && layer_has_state edge; then
        cur_internal=$(current_alb_internal) || exit 1
        { [ "$cur_internal" = none ] || [ "$cur_internal" = "$want_internal" ]; } || need_none=1
      fi
      if [ "$need_none" = 1 ]; then
        echo; echo "Edge goes to origin_mode=none first (certificates or ALB replacement)."
        run_step edge -var origin_mode=none
      fi
      run_step service ;;
    edge)
      ov=
      for kv in "$@"; do case "$kv" in origin_mode=none) ov=none ;; esac; done
      if [ "$ov" = none ] && ! layer_has_state edge; then
        echo; ok "edge: origin_mode=none and no edge state yet; nothing to do"
      else
        run_step edge
      fi ;;
    *) run_step "$layer" ;;
  esac
done 3<<EOF
$steps
EOF

echo; ok "$day target state reached"
