# shellcheck shell=bash
# Per-day target state and small shared helpers for up.sh, down.sh, verify-teardown.sh, tf.sh.
# Source AFTER lib/common.sh and after load_env. Works on bash 3.2.

# Drop ambient Terraform and AWS settings so only lab.env (through tf.sh and the aws wrappers) decides
# what is changed. Call it FIRST, right after load_env, before any identity check.
#  * TF_VAR_* is REFUSED (not silently dropped): persist toggles in labs/out/<layer>.local.tfvars.
#  * TF_CLI_ARGS*, TF_DATA_DIR, TF_REATTACH_PROVIDERS and every AWS_* (keys, profile, region, endpoints)
#    are removed. AWS_CONFIG_FILE and AWS_SHARED_CREDENTIALS_FILE only say WHERE profiles live: kept.
#  * TF_WORKSPACE is pinned to "default"; layer_has_state / tf.sh refuse a layer whose directory selected
#    another workspace.
lab_clean_env() {
  local v bad=
  for v in $(compgen -v); do
    case "$v" in TF_VAR_*) bad="$bad $v" ;; esac
  done
  [ -z "$bad" ] || die "environment variable(s)$bad would change Terraform inputs behind your back. Unset them and put the value in labs/out/<layer>.local.tfvars instead."
  for v in $(compgen -v); do
    case "$v" in
      AWS_CONFIG_FILE|AWS_SHARED_CREDENTIALS_FILE) ;;
      AWS_*|TF_CLI_ARGS*|TF_WORKSPACE|TF_DATA_DIR|TF_REATTACH_PROVIDERS) unset "$v" ;;
    esac
  done
  export TF_WORKSPACE=default
  return 0
}

# lab_out_dir : absolute path of labs/out (created). A relative LAB_OUT_DIR would break -var-file under -chdir.
lab_out_dir() {
  local d=${LAB_OUT_DIR:-$LABS_DIR/out}
  mkdir -p "$d" || die "cannot create $d"
  (cd "$d" && pwd -P) || die "cannot resolve $d"
}

# Where a layer lives. "partner" is the Day 9 capstone stack (created by a later task).
layer_dir() {
  case "$1" in
    base|service|edge|xacct) printf '%s' "$LAYERS_DIR/$1" ;;
    partner) printf '%s' "${LAB_CAPSTONE_DIR:-$LABS_DIR/capstone}/partner" ;;
    *) die "unknown layer '$1' (base, service, edge, xacct or partner)" ;;
  esac
}

# check_workspace LAYER : refuse a layer directory that selected a non-default workspace (its state would
# live under terraform.tfstate.d/ where this lab never looks).
check_workspace() {
  local d w f
  d=$(layer_dir "$1") || exit 1
  f=$d/.terraform/environment
  [ -f "$f" ] || return 0
  w=$(cat "$f")
  [ "$w" = default ] || die "layer '$1' has the Terraform workspace '$w' selected ($f). The labs use the default workspace only: run  terraform -chdir=$d workspace select default  (and destroy what the other workspace holds first)."
}

# _state_json FILE FILTER : run a jq filter over exactly ONE state document. Anything else (several
# documents, not JSON, no resources array) is an error, never "empty".
_state_json() {
  jq -s -er "if length != 1 then error(\"not exactly one JSON document\") elif (.[0].resources | type) != \"array\" then error(\"no resources array\") else .[0] | $2 end" "$1" 2>/dev/null \
    || die "state file $1 is unreadable (not exactly one JSON document with a resources array); refusing to guess what exists. If $1.backup is readable, keep a copy of the bad file and restore that one."
}

# state_guard LAYER : fail closed on state this lab cannot read with certainty:
# errored.tfstate (a save that failed), a populated terraform.tfstate.d (workspaces), and a
# terraform.tfstate.backup with managed resources while terraform.tfstate itself is missing.
state_guard() {
  local d b m
  d=$(layer_dir "$1") || exit 1
  check_workspace "$1"
  [ ! -e "$d/errored.tfstate" ] || die "layer '$1' has $d/errored.tfstate: Terraform could not save its state. Recover it first (terraform -chdir=$d state push errored.tfstate), delete errored.tfstate once the push succeeded, then rerun."
  if [ -d "$d/terraform.tfstate.d" ] && [ -n "$(find "$d/terraform.tfstate.d" -mindepth 1 -maxdepth 1 ! \( -type f -name '.*' \) | sed -n 1p)" ]; then
    die "layer '$1' has workspace state under $d/terraform.tfstate.d. The labs use the default workspace only; destroy and remove what the other workspace holds first."
  fi
  b=$d/terraform.tfstate.backup
  if [ ! -f "$d/terraform.tfstate" ] && [ -f "$b" ]; then
    m=$(_state_json "$b" '[.resources[] | select((.mode // "managed") == "managed")] | length') || exit 1
    [ "$m" = 0 ] || die "layer '$1' has only a state backup ($b) with $m managed resource(s) and no terraform.tfstate. Restore it (copy it to terraform.tfstate) before anything else."
  fi
}

# layer_has_state LAYER : 0 when the layer's local state holds resources, 1 when it does not.
layer_has_state() {
  local d n
  d=$(layer_dir "$1") || exit 1
  state_guard "$1"
  [ -f "$d/terraform.tfstate" ] || return 1
  n=$(_state_json "$d/terraform.tfstate" '.resources | length') || exit 1
  [ "$n" -gt 0 ]
}

# layer_b_count LAYER : managed resources (also inside modules) on the aws.partner provider = account B.
layer_b_count() {
  local d
  d=$(layer_dir "$1") || exit 1
  state_guard "$1"
  [ -f "$d/terraform.tfstate" ] || { echo 0; return 0; }
  _state_json "$d/terraform.tfstate" '[.resources[] | select((.mode // "managed") == "managed" and ((.provider // "") | test("[.]partner$")))] | length'
}

# layer_has_type LAYER TYPE : 0 when the state FILE holds a managed resource of that type (modules included).
# Outputs can be wiped by a failed destroy while resources remain, so "outputs are null" proves nothing.
layer_has_type() {
  local d n
  d=$(layer_dir "$1") || exit 1
  state_guard "$1"
  [ -f "$d/terraform.tfstate" ] || return 1
  n=$(jq -s -er --arg t "$2" 'if length != 1 then error("multi") else [.[0].resources[]? | select((.mode // "managed") == "managed" and .type == $t and (((.provider // "") | test("[.]partner$")) | not))] | length end' "$d/terraform.tfstate" 2>/dev/null) \
    || die "state file $d/terraform.tfstate is unreadable; refusing to guess."
  [ "$n" -gt 0 ]
}

# day_has_layer DAY LAYER : 0 when the day table has a step for LAYER
day_has_layer() { day_steps "$1" | awk -v l="$2" '$1 == l { f = 1 } END { exit !f }'; }

# local_tfvars_refuse_comments FILE : block comments could hide a line from the greps that guard it
local_tfvars_refuse_comments() {
  local hit
  [ "$(head -c3 "$1" | od -An -tx1 | tr -d ' \n')" != efbbbf ] || die "$1 starts with a UTF-8 BOM: the labs cannot check the first line. Save it as UTF-8 without BOM."
  hit=$(/usr/bin/grep -n '/\*' "$1" | sed -n 1p)
  [ -z "$hit" ] || die "$1:${hit%%:*} contains a block comment (/*): the labs cannot check what it hides. Use # comments, one setting per line."
}

# day_layer_vars DAY LAYER : "k=v ..." the day table sets for LAYER ("@edge" resolved to the edge
# layer's cert_arn_regional, or empty). Empty output when the layer has no step that day.
day_layer_vars() {
  local line kv v out=
  line=$(day_steps "$1" | awk -v l="$2" '$1 == l { sub(/^[^ ]+ ?/, ""); print; exit }') || return 1
  for kv in $line; do
    v=${kv#*=}
    if [ "$v" = "@edge" ]; then
      v=
      if layer_has_state edge; then
        v=$(tf_out edge cert_arn_regional) || exit 1
        [ "$v" != null ] || v=
      fi
    fi
    out="$out ${kv%%=*}=$v"
  done
  printf '%s' "${out# }"
}

# day_steps DAY : the target state of a day, one step per line, in apply order:
#     LAYER [var=value ...]
# A value of "@edge" means "the edge layer's cert_arn_regional output, or empty" (resolved by up.sh).
# up.sh adds the "edge none first" step itself when a domain's certificates do not exist yet or the
# ALB is about to be replaced. Reads $DOMAIN_NAME and $ENABLE_ACCOUNT_B (call load_env first).
day_steps() {
  local day=${1#day} cert="cert_arn=" svc="deployment_strategy=ROLLING scaling_mode=none"
  [ -z "$DOMAIN_NAME" ] || cert="cert_arn=@edge"
  case "$day" in
    1) echo "base" ;;
    2|3) echo "base"; echo "service alb_internal=false ingress_mode=public cert_arn= $svc" ;;
    4|6) echo "base"; echo "service alb_internal=false ingress_mode=cloudfront_prefix_list $cert $svc"
         echo "edge origin_mode=public_alb enable_waf=false" ;;
    5) echo "base"; echo "service alb_internal=false ingress_mode=cloudfront_prefix_list $cert $svc"
       echo "edge origin_mode=public_alb enable_waf=true waf_mode=count" ;;
    7|8) echo "base"; echo "service alb_internal=true ingress_mode=vpc_origin cert_arn= $svc"   # no cert on the service here
         echo "edge origin_mode=none enable_waf=false"; echo "xacct" ;;
    9) echo "base"; [ "$ENABLE_ACCOUNT_B" != true ] || echo "partner" ;;
    *) return 1 ;;
  esac
}

# check_b_flag LAYER : refuse when ENABLE_ACCOUNT_B=false but the layer's state still holds resources on the
# aws.partner provider (account B): flipping the flag first strands them. Dies; flips nothing.
check_b_flag() {
  local n
  [ "$ENABLE_ACCOUNT_B" != true ] || return 0
  case "$1" in base|service|xacct|partner) ;; *) return 0 ;; esac
  n=$(layer_b_count "$1") || exit 1
  [ "$n" = 0 ] || die "layer '$1' still holds $n resource(s) in account B but ENABLE_ACCOUNT_B=false. Set ENABLE_ACCOUNT_B=true, destroy the B resources (./down.sh), and only then set it to false."
}

# lab_accounts : "account A ID, account B ID|off", for prompts
lab_accounts() {
  printf 'account A %s, account B %s' "$ACCOUNT_A_ID" "$([ "$ENABLE_ACCOUNT_B" = true ] && echo "$ACCOUNT_B_ID" || echo off)"
}

# ---- where state can live: $LAYERS_DIR, the reference layers and the Day 9 work folder ----
# LAB_REF_LAYERS_DIR is for tests (like LAB_CAPSTONE_DIR): the reference layers are always looked at.
capstone_work_dir() { printf '%s' "${LAB_CAPSTONE_DIR:-$LABS_DIR/capstone}/work"; }
phys_dir() { (cd "$1" 2>/dev/null && pwd -P); }

# layer_count LAYER : resources in the layer's state (0 when there is no state); dies when it cannot tell
layer_count() {
  local d
  d=$(layer_dir "$1") || exit 1
  state_guard "$1"
  [ -f "$d/terraform.tfstate" ] || { echo 0; return 0; }
  _state_json "$d/terraform.tfstate" '.resources | length'
}

# state_dirs : "LAYER|ROOT" for every existing layer directory, each physical directory once
# (capstone/work/base is a link to the reference base). Use the root as LAYERS_DIR.
state_dirs() {
  local r l d p seen='|'
  for r in "$LAYERS_DIR" "${LAB_REF_LAYERS_DIR:-$LABS_DIR/layers}" "$(capstone_work_dir)"; do
    for l in base service edge xacct; do
      d=$r/$l
      [ -d "$d" ] || continue
      p=$(phys_dir "$d") || die "cannot enter $d to look for state"
      case "$seen" in *"|$p|"*) continue ;; esac
      seen="$seen$p|"
      printf '%s|%s\n' "$l" "$r"
    done
  done
  printf 'partner|%s\n' "$LAYERS_DIR"
}

# live_states [b] : "LAYER in ROOT" per state that holds resources (with b: resources in account B). Fails closed.
live_states() {
  local l r n list
  list=$(state_dirs) || exit 1
  while IFS='|' read -r l r; do
    if [ "${1:-}" = b ]; then n=$(LAYERS_DIR=$r; layer_b_count "$l") || exit 1
    else n=$(LAYERS_DIR=$r; layer_count "$l") || exit 1; fi
    [ "$n" = 0 ] || echo "$l ($n in $([ "$l" = partner ] && layer_dir partner || echo "$r/$l"))"
  done <<EOF
$list
EOF
}

# _in_list WORD LIST : WORD is one of the space-separated words of LIST
_in_list() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }

# identity_problem OUT_DIR [LAYER] : prints why ACCOUNT_A_ID / ACCOUNT_B_ID must not be used with the states that
# exist (nothing when all is well). Two sources: the ids recorded by tf.sh beside name_prefix, and the accounts in
# the resource ARNs of the states. The ARNs win: a record they contradict is ignored (record_identity then corrects
# it), and no message sends anyone to an account they contradict.
# Every state is read, and an unreadable one is fatal, when LAYER is not given or a record is missing (it is about to
# be written). With LAYER and the records present, only LAYER's own state must be readable and free of foreign
# accounts: a broken state elsewhere must not block the teardown of a good layer. Call it directly in $( ).
identity_problem() {
  local out=$1 only=${2:-} fa fb ra rb strict=0 l r d js line side acct list own live arn_a= arn_b= foreign= known
  fa=$out/account_a_id; fb=$out/account_b_id
  ra=; [ ! -f "$fa" ] || ra=$(sed -n 1p "$fa")
  rb=; [ ! -f "$fb" ] || rb=$(sed -n 1p "$fb")
  if [ -z "$only" ] || [ -z "$ra" ] || { [ "$ENABLE_ACCOUNT_B" = true ] && [ -z "$rb" ]; }; then strict=1; fi
  list=$(state_dirs) || exit 1
  while IFS='|' read -r l r; do
    own=0; if [ "$l" = "$only" ] && [ "$r" = "$LAYERS_DIR" ]; then own=1; fi
    d=$(LAYERS_DIR=$r; layer_dir "$l") || exit 1
    if [ "$strict" = 1 ] || [ "$own" = 1 ]; then (LAYERS_DIR=$r; state_guard "$l") || exit 1; fi
    [ -f "$d/terraform.tfstate" ] || continue
    js='[.resources[] | select((.mode // "managed") == "managed") | (.provider // "") as $p
      | (if ($p | test("[.]partner$")) then "B" elif ($p | test("\"\\]$")) or $p == "" then "A" else "X" end) as $side
      | .instances[]? | .attributes.arn? | strings | split(":") | select(length > 5) | .[4] | select(test("^[0-9]{12}$"))
      | "\($side)=\(.)"] | unique | join(" ")'
    if [ "$strict" = 1 ] || [ "$own" = 1 ]; then line=$(_state_json "$d/terraform.tfstate" "$js") || exit 1
    else line=$(_state_json "$d/terraform.tfstate" "$js" 2>/dev/null) || continue; fi
    for acct in $line; do
      side=${acct%%=*}; acct=${acct#*=}
      case "$side" in
        A) _in_list "$acct" "$arn_a" || arn_a="${arn_a:+$arn_a }$acct" ;;
        B) _in_list "$acct" "$arn_b" || arn_b="${arn_b:+$arn_b }$acct" ;;
      esac
      if [ "$strict" = 1 ] || [ "$own" = 1 ]; then
        [ "$acct" = "$ACCOUNT_A_ID" ] || [ "$acct" = "$ACCOUNT_B_ID" ] || foreign=${foreign:-"account $acct (layer $l, $d)"}
      fi
    done
  done <<EOF
$list
EOF
  # 1. the ARNs against lab.env
  known="The record files ($fa, $fb) are corrected by the next ./tf.sh run"
  if [ -n "$arn_a" ] && ! _in_list "$ACCOUNT_A_ID" "$arn_a"; then
    echo "ACCOUNT_A_ID is $ACCOUNT_A_ID but the account A resources in the Terraform states are in account ${arn_a// / and }. Set ACCOUNT_A_ID=${arn_a%% *} and its profile in lab.env and rerun. $known; do not edit them by hand. To move to another account, run ./down.sh --all with that id first."
    return 0
  fi
  if [ "$ENABLE_ACCOUNT_B" = true ] && [ -n "$arn_b" ] && ! _in_list "$ACCOUNT_B_ID" "$arn_b"; then
    echo "ACCOUNT_B_ID is $ACCOUNT_B_ID but the account B resources in the Terraform states are in account ${arn_b// / and }. Set ACCOUNT_B_ID=${arn_b%% *} and its profile in lab.env and rerun. $known; do not edit them by hand. To move to another account, run ./down.sh --all with that id first."
    return 0
  fi
  if [ -n "$foreign" ]; then
    echo "the Terraform states hold resources in $foreign, which is neither ACCOUNT_A_ID ($ACCOUNT_A_ID) nor ACCOUNT_B_ID (${ACCOUNT_B_ID:-empty}) in lab.env. Put the id that account belongs to (A or B) and its profile back in lab.env and rerun. $known."
    return 0
  fi
  # 2. the records against lab.env; a record the ARNs contradict proves nothing
  if [ -n "$ra" ] && [ "$ra" != "$ACCOUNT_A_ID" ] && { [ -z "$arn_a" ] || _in_list "$ra" "$arn_a"; }; then
    live=$(live_states) || exit 1
    [ -z "$live" ] || { echo "ACCOUNT_A_ID is $ACCOUNT_A_ID but $fa says these labs were built with account $ra and state remains:" $live". Put ACCOUNT_A_ID=$ra (and its profile) back and destroy with ./down.sh --all, then change it. Only if you know that record is wrong, delete $fa and rerun: the states are then checked again."; return 0; }
  fi
  if [ "$ENABLE_ACCOUNT_B" = true ] && [ -n "$rb" ] && [ "$rb" != "$ACCOUNT_B_ID" ] && { [ -z "$arn_b" ] || _in_list "$rb" "$arn_b"; }; then
    live=$(live_states b) || exit 1
    [ -z "$live" ] || { echo "ACCOUNT_B_ID is $ACCOUNT_B_ID but $fb says the resources in account B were built with $rb and state remains:" $live". Put ACCOUNT_B_ID=$rb (and its profile) back and destroy with ./down.sh --all, then change it. Only if you know that record is wrong, delete $fb and rerun: the states are then checked again."; return 0; }
  fi
  return 0
}

# record_identity OUT_DIR : remember which accounts the labs are built in (call after identity_problem said nothing)
record_identity() {
  printf '%s\n' "$ACCOUNT_A_ID" > "$1/account_a_id" || die "cannot write $1/account_a_id"
  [ "$ENABLE_ACCOUNT_B" != true ] || printf '%s\n' "$ACCOUNT_B_ID" > "$1/account_b_id" || die "cannot write $1/account_b_id"
}

# capstone_held : the Day 9 roots (capstone/work) whose state holds resources, on one line; empty when none
capstone_held() {
  local w l n held=
  w=$(capstone_work_dir)
  for l in service edge xacct; do
    [ -d "$w/$l" ] || continue
    n=$(LAYERS_DIR=$w; layer_count "$l") || exit 1
    [ "$n" = 0 ] || held="$held $l"
  done
  printf '%s' "${held# }"
}

# capstone_guard : while the learner's own Day 9 stack exists, LAYERS_DIR must point at it
capstone_guard() {
  local held w
  held=$(capstone_held) || exit 1
  [ -n "$held" ] || return 0
  w=$(capstone_work_dir)
  [ "$(phys_dir "$LAYERS_DIR")" != "$(phys_dir "$w")" ] || return 0
  die "your Day 9 stack still holds resources ($held in $w) but LAYERS_DIR is $LAYERS_DIR, so this would act on other layers under the same names. Run  export LAYERS_DIR=\"$w\"  first. Leaving it unset is right only after step 3 of capstone/teardown.md. Nothing was changed."
}

# learner_provider_guard DIR : a root outside labs/layers (Day 9) must pin every provider "aws" block: profile and
# allowed_account_ids, and the block for account B must be called partner (teardown counts B resources by that name).
# Dies naming the file and line; unreadable HCL is a refusal too.
learner_provider_guard() {
  local d p f bad list j
  d=$1
  p=$(phys_dir "$d") || die "cannot enter $d"
  case "$p/" in "$(phys_dir "$LABS_DIR/layers")"/*) return 0 ;; esac
  list=$(find -L "$d" -name .terraform -prune -o -type f \( -name '*.tf' -o -name '*.tf.json' \) -print) || die "cannot list the files in $d"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      *.tf.json)
        j=$(jq -r 'if type == "object" and (has("provider") | not) then "ok" else "bad" end' "$f" 2>/dev/null)
        [ "$j" = ok ] || die "$f: write provider blocks in a .tf file (the labs check them there, not in .tf.json)."
        continue ;;
    esac
    bad=$(LC_ALL=C awk -f "$LABS_DIR/lib/provider_blocks.awk" "$f") || die "$f: cannot read the provider blocks (awk failed)."
    [ -z "$bad" ] || die "$f: $bad. Every provider \"aws\" block in your root needs  profile  (var.profile_a or var.profile_b) and  allowed_account_ids , and the one for account B needs  alias = \"partner\" . Without them it could act on another account, or be missed at teardown."
  done <<EOF
$list
EOF
}

# ---- one up.sh or down.sh at a time (they share plan files, labs/out/day and the variable files) ----
LAB_LOCK=
lab_lock() { # lab_lock OUT_DIR LABEL ; release with lab_unlock in an EXIT trap
  local d=$1/run.lock owner
  if ! mkdir "$d" 2>/dev/null; then
    [ -d "$d" ] || die "cannot create $d"
    owner=$(cat "$d/owner" 2>/dev/null)
    die "${owner:-another up.sh or down.sh} is still running in another terminal. Let it finish. If none is running (closed terminal, crash), clear the stale lock with  rm -rf \"$d\"  and rerun. Nothing was changed."
  fi
  LAB_LOCK=$d
  printf '%s (pid %s)\n' "$2" "$$" > "$d/owner"
}
lab_unlock() { [ -z "$LAB_LOCK" ] || rm -rf "$LAB_LOCK"; LAB_LOCK=; }
