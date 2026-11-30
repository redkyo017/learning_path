#!/usr/bin/env bash
# The only way scripts and learners run Terraform in the labs.
#
#   tf.sh LAYER plan|apply|destroy|output [terraform args]
#   LAYER: base | service | edge | xacct | partner (Day 9 capstone)
#
# Before anything runs it drops ambient AWS_*/TF_* settings (TF_VAR_* is refused), checks that the profiles
# in lab.env really are accounts A (and B when ENABLE_ACCOUNT_B=true), and pins the default workspace.
# Inputs, later ones win:
#   1. labs/out/LAYER.tfvars.json written from lab.env (+ image tag, caller ARN for base, zone for edge)
#   2. the day table's values for this layer (day named in labs/out/day, written by up.sh)
#   3. labs/out/LAYER.local.tfvars if it exists: YOUR persistent toggles (identity variables refused)
#   4. -var arguments you pass now
# Credentials always come from the profile. Identity variables, -var-file, -state, -backup and -lock are refused.
# Terraform itself gets AWS_PROFILE=PROFILE_A (the account just verified), so a provider block that names no profile
# cannot fall back to the terminal's default; a Day 9 root whose provider "aws" blocks lack profile or
# allowed_account_ids is refused.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=lib/days.sh
. "$HERE/lib/days.sh"

usage() {
  cat <<'EOT'
usage: tf.sh LAYER plan|apply|destroy|output [terraform args]
  LAYER   base | service | edge | xacct | partner
  example: tf.sh service apply -var enable_probe=true -var ingress_mode=public
Values come from lab.env, the current day (labs/out/day) and labs/out/LAYER.local.tfvars (your
persistent toggles), then from -var arguments given now.
Identity variables and -var-file are refused. Needs labs/lab.env.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -ge 2 ] || { usage >&2; exit 2; }
layer=$1; cmd=$2; shift 2
case "$layer" in base|service|edge|xacct|partner) ;; *) usage >&2; die "unknown layer '$layer'" ;; esac
case "$cmd" in plan|apply|destroy|output) ;; *) usage >&2; die "unknown command '$cmd' (plan, apply, destroy or output)" ;; esac

# --- refuse arguments that change who, where or which state, before any AWS call ---
protected=" name_prefix region profile_a profile_b account_a_id account_b_id enable_account_b service_state_path "
protected_re='name_prefix|region|profile_a|profile_b|account_a_id|account_b_id|enable_account_b|service_state_path'
OUT_DIR=$(lab_out_dir) || exit 1
expect_var=0; planfile=
for a in "$@"; do
  name=
  if [ "$expect_var" = 1 ]; then name=${a%%=*}; expect_var=0
  else
    case "$a" in
      -var-file|-var-file=*|--var-file|--var-file=*) die "-var-file is not allowed: tf.sh passes the files it builds (put toggles in $OUT_DIR/$layer.local.tfvars)." ;;
      -state|-state=*|--state|--state=*|-state-out|-state-out=*|--state-out|--state-out=*|-backup|-backup=*|--backup|--backup=*)
        die "$a is not allowed: the labs use the state file in the layer directory only." ;;
      -lock=*|--lock=*) die "$a is not allowed: the state lock stays on (-lock-timeout=60s waits for it)." ;;
      -var|--var) expect_var=1 ;;
      -var=*) name=${a#-var=}; name=${name%%=*} ;;
      --var=*) name=${a#--var=}; name=${name%%=*} ;;
      -out|--out) die "-out needs the form -out=$OUT_DIR/$layer.tfplan (the only plan file tf.sh accepts)." ;;
      -out=*|--out=*) [ "${a#*=}" = "$OUT_DIR/$layer.tfplan" ] || die "-out must be $OUT_DIR/$layer.tfplan." ;;
      *.tfplan)
        [ "$cmd" = apply ] && [ "$a" = "$OUT_DIR/$layer.tfplan" ] && [ -f "$a" ] \
          || die "only the plan this layer saved ($OUT_DIR/$layer.tfplan) can be applied from a file."
        planfile=$a ;;
    esac
  fi
  if [ -n "$name" ]; then
    case "$protected" in *" $name "*) die "-var $name is set from lab.env or by the labs and cannot be overridden here." ;; esac
  fi
done

load_env
lab_clean_env
export AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true   # also on the saved-plan path
require_region
require_account A
[ "$ENABLE_ACCOUNT_B" != true ] || require_account B
# Terraform's fallback identity is the verified account A, never the default profile of this terminal. Providers that
# set profile, and the B alias with its dummy static keys, are not affected (provider arguments win over AWS_PROFILE).
export AWS_PROFILE="$PROFILE_A"
command -v terraform >/dev/null 2>&1 || die "terraform not found on PATH"
command -v jq >/dev/null 2>&1 || die "jq not found on PATH"

dir=$(layer_dir "$layer") || exit 1
[ -d "$dir" ] || die "layer directory not found: $dir"

state_guard "$layer"   # includes the workspace check; stale or unreadable state stops every command
# --- never flip B off underneath B resources ---
[ "$cmd" = output ] || check_b_flag "$layer"
if [ "$cmd" != output ]; then
  # a fault drill leaves STATE_DIR/hold.json; never name the fault or the side here.
  if [ -e "$STATE_DIR/hold.json" ] || [ -L "$STATE_DIR/hold.json" ]; then
    warn "a fault drill is active: an apply can undo it behind your back. Run ./fault.sh restore first."
  fi
  capstone_guard
  [ "$layer" = partner ] || learner_provider_guard "$dir"
  problem=$(identity_problem "$OUT_DIR" "$layer") || exit 1
  [ -z "$problem" ] || die "$problem Nothing was changed."
fi

# --- NAME_PREFIX must not change while anything exists: prefix checks (verify) would miss it ---
umask 077
np_file=$OUT_DIR/name_prefix
if [ -f "$np_file" ] && [ "$(cat "$np_file")" != "$NAME_PREFIX" ]; then
  live=$(live_states) || exit 1
  [ -z "$live" ] || die "NAME_PREFIX is '$NAME_PREFIX' but this lab was built with '$(cat "$np_file")' (layer "$live" has state). Change it back, run ./down.sh --all, then change it."
fi
printf '%s\n' "$NAME_PREFIX" > "$np_file" || die "cannot write $np_file"
[ "$cmd" = output ] || record_identity "$OUT_DIR"

if [ -n "$planfile" ]; then   # apply exactly the plan that was shown; it already holds every input
  echo "tf.sh: layer=$layer dir=$dir plan=$planfile" >&2
  exec terraform -chdir="$dir" apply "$@"
fi

vf=$OUT_DIR/$layer.tfvars.json
local_vars=$OUT_DIR/$layer.local.tfvars
day=
if [ -f "$OUT_DIR/day" ]; then
  day=$(sed -n 1p "$OUT_DIR/day")
  case "$day" in day[1-9]) ;; *) die "$OUT_DIR/day holds '$day', not day1..day9. Run ./up.sh dayN or delete the file." ;; esac
fi
if [ -f "$local_vars" ]; then
  local_tfvars_refuse_comments "$local_vars"
  if /usr/bin/grep -Eq "^[[:space:]]*($protected_re)[[:space:]]*=" "$local_vars"; then
    die "$local_vars sets an identity variable ($protected_re are not yours to override)."
  fi
fi
plain=
for f in "$dir"/terraform.tfvars "$dir"/terraform.tfvars.json "$dir"/*.auto.tfvars "$dir"/*.auto.tfvars.json; do
  [ -f "$f" ] && plain="$plain $(basename "$f")"
done
[ -z "$plain" ] || echo "WARN: $dir has$plain: Terraform loads it behind this script's back, so those values apply to every run. Move your toggles to $local_vars and delete it." >&2

if [ "$ENABLE_ACCOUNT_B" = true ]; then pb=$PROFILE_B; ab=$ACCOUNT_B_ID; else pb=; ab=; fi
vars=$(jq -n --arg name_prefix "$NAME_PREFIX" --arg region "$REGION" --arg profile_a "$PROFILE_A" \
  --arg account_a_id "$ACCOUNT_A_ID" --arg profile_b "$pb" --arg account_b_id "$ab" \
  --argjson enable_account_b "$ENABLE_ACCOUNT_B" \
  '{name_prefix:$name_prefix, region:$region, profile_a:$profile_a, account_a_id:$account_a_id,
    profile_b:$profile_b, account_b_id:$account_b_id, enable_account_b:$enable_account_b}') \
  || die "could not build the variable file"

image_tag_file=$OUT_DIR/image_tag
read_image_tag() { # sets IMAGE_TAG; empty when absent
  IMAGE_TAG=
  [ -f "$image_tag_file" ] || return 0
  IMAGE_TAG=$(sed -n 1p "$image_tag_file")
  case "$IMAGE_TAG" in ''|*[!A-Za-z0-9_.-]*) die "$image_tag_file does not hold a valid image tag; run build-push.sh again." ;; esac
}

case "$layer" in
  base)
    if [ "$cmd" = output ]; then principal=; else
      idout=$(aws_a sts get-caller-identity --query '[Account,Arn]' --output text) || exit 1
      idout=${idout##*$'\n'}
      cacct=${idout%%$'\t'*}; carn=${idout##*$'\t'}
      [ "$cacct" = "$ACCOUNT_A_ID" ] || die "caller account '$cacct' is not ACCOUNT_A_ID; refusing."
      case "$carn" in
        *:root) die "you are signed in as the account root user. The diag role must trust an IAM user or role: sign in as one and retry." ;;
        arn:aws:iam::*:user/*) principal=$carn ;;
        arn:aws:sts::*:assumed-role/*/*)
          rname=${carn#*:assumed-role/}; rname=${rname%%/*}
          # the role ARN carries a path for SSO roles (aws-reserved/sso.amazonaws.com/...): ask IAM, do not build it
          principal=$(aws_a iam get-role --role-name "$rname" --query Role.Arn --output text) || exit 1 ;;
        *) die "cannot derive a diag principal from caller '$carn' (need an IAM user or an assumed role)." ;;
      esac
      case "$principal" in
        "arn:aws:iam::$ACCOUNT_A_ID:user/"*|"arn:aws:iam::$ACCOUNT_A_ID:role/"*) ;;
        *) die "derived diag principal '$principal' is not a user or role of account A." ;;
      esac
      vars=$(printf '%s' "$vars" | jq --arg p "$principal" '. + {diag_principal_arns: [$p]}') || exit 1
    fi ;;
  service)
    read_image_tag
    if [ -z "$IMAGE_TAG" ]; then
      case "$cmd" in
        plan|apply) die "no image tag: $image_tag_file is missing. Run build-push.sh first." ;;
        *) IMAGE_TAG=unset ;;
      esac
    fi
    [ "$cmd" = output ] || [ -n "$MY_IP_CIDR" ] || die "MY_IP_CIDR is empty in lab.env (the service allow-list)."
    vars=$(printf '%s' "$vars" | jq --arg t "$IMAGE_TAG" --arg c "$MY_IP_CIDR" '. + {image_tag: $t, allow_cidrs: [$c]}') || exit 1 ;;
  xacct)
    read_image_tag
    vars=$(printf '%s' "$vars" | jq --arg t "$IMAGE_TAG" '. + {image_tag: $t}') || exit 1 ;;
  edge)
    zid=
    if [ -n "$DOMAIN_NAME" ]; then
      # the zone may be the domain itself or a parent of it (lab.example.net inside example.net): longest public suffix wins
      zones=$(aws_a route53 list-hosted-zones --output json) || exit 1
      zid=$(printf '%s' "$zones" | jq -er --arg d "$DOMAIN_NAME" \
        '($d | ascii_downcase) as $dl
         | [.HostedZones[] | select(.Config.PrivateZone == false) | (.Name | rtrimstr(".") | ascii_downcase) as $n
            | select($dl == $n or ($dl | endswith("." + $n))) | {id: .Id, len: ($n | length)}]
         | (map(.len) | max) as $m | [.[] | select(.len == $m)]
         | if length == 1 then (.[0].id | sub("^/hostedzone/"; "")) else error("need exactly one") end') \
        || die "expected exactly one public Route 53 hosted zone that is, or contains, $DOMAIN_NAME in account A."
    fi
    vars=$(printf '%s' "$vars" | jq --arg d "$DOMAIN_NAME" --arg z "$zid" '. + {domain_name: $d, hosted_zone_id: $z}') || exit 1 ;;
esac

printf '%s\n' "$vars" > "$vf.tmp" && mv "$vf.tmp" "$vf" || die "cannot write $vf"

initout=$(terraform -chdir="$dir" init -input=false 2>&1) || { printf '%s\n' "$initout" >&2; die "terraform init failed in layer '$layer'."; }

tfargs=()
dv=
if [ "$cmd" != output ] && [ -n "$day" ]; then dv=$(day_layer_vars "$day" "$layer") || exit 1; fi
if [ "$cmd" != output ]; then
  tfargs=(-var-file="$vf")
  for kv in $dv; do tfargs+=(-var "$kv"); done
  [ ! -f "$local_vars" ] || tfargs+=(-var-file="$local_vars")
  if [ -n "$day" ] && ! day_has_layer "$day" "$layer"; then
    echo "WARN: $day has no setting for layer $layer: its own defaults (and $local_vars, if any) apply, not a day's state." >&2
  fi
  echo "tf.sh: layer=$layer dir=$dir day=${day:-none (no $OUT_DIR/day)} local-vars=$([ -f "$local_vars" ] && echo "$local_vars" || echo none)" >&2
fi
case "$cmd" in
  output) exec terraform -chdir="$dir" output "$@" ;;
  *) exec terraform -chdir="$dir" "$cmd" ${tfargs[@]+"${tfargs[@]}"} "$@" ;;
esac
