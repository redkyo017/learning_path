#!/usr/bin/env bash
# Runs Terraform for the two Day 1 drills (NOT a layer, so tf.sh does not apply). It makes the same checks tf.sh makes
# for a layer, in a drill-sized form: lab.env decides the profile and account; the account is verified before anything
# runs; ambient AWS_*/TF_* settings are dropped (TF_VAR_* is refused); endpoint overrides are ignored; and a drill
# directory is refused when it holds errored.tfstate, workspace state (dotfiles such as .DS_Store ignored), a
# non-default workspace, or a lone terraform.tfstate.backup with managed resources. It does not call state_guard
# itself because that function only knows the layer directories.
#
#   drill-tf.sh import  init|validate|plan|apply|destroy|state|output [flags]
#   drill-tf.sh lock    bucket-create|bucket-delete|init|plan|apply|destroy|state [flags]
#
# Allowed flags: -auto-approve  -input=false  -no-color  -lock-timeout=DURATION  -generate-config-out=generated.tf
# (import only). Anything else is refused. plan/apply/destroy/state run init first when needed.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: drill-tf.sh import|lock SUBCOMMAND [flags]
  import  directory drill/import: adopt the hand-made role <prefix>-d1-imported into a local state file
  lock    directory drill/lock: S3 backend with use_lockfile = true in bucket <prefix>-d1-state-<account id>
          (bucket-create / bucket-delete manage that bucket; the bucket is not versioned: the state is disposable)
flags: -auto-approve -input=false -no-color -lock-timeout=DURATION -generate-config-out=generated.tf (import only)
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -ge 2 ] || { usage >&2; exit 2; }
which=$1; sub=$2; shift 2
case "$which" in import|lock) ;; *) usage >&2; exit 2 ;; esac

for a in "$@"; do
  case "$a" in
    -auto-approve|-input=false|-no-color) ;;
    -lock-timeout=[0-9]*[smh]) ;;
    -generate-config-out=generated.tf) [ "$which" = import ] || die "-generate-config-out belongs to the import drill" ;;
    *) die "flag '$a' is not allowed here (see --help)" ;;
  esac
done

load_env
lab_clean_env
export AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true
require_region
require_account A
command -v terraform >/dev/null 2>&1 || die "terraform not found on PATH"
dir=$HERE/drill/$which
[ -d "$dir" ] || die "missing directory $dir"
BUCKET=$NAME_PREFIX-d1-state-$ACCOUNT_A_ID
KEY=day1/terraform.tfstate

# drill_guard: the same fail-closed checks state_guard makes for a layer
drill_guard() {
  local w m
  [ ! -e "$dir/errored.tfstate" ] || die "$dir/errored.tfstate exists: Terraform could not save its state. Recover it (terraform -chdir=$dir state push errored.tfstate), delete the file, rerun."
  if [ -d "$dir/terraform.tfstate.d" ] && [ -n "$(find "$dir/terraform.tfstate.d" -mindepth 1 -maxdepth 1 ! \( -type f -name '.*' \) | sed -n 1p)" ]; then
    die "$dir has workspace state under terraform.tfstate.d; the drills use the default workspace only."
  fi
  if [ ! -f "$dir/terraform.tfstate" ] && [ -f "$dir/terraform.tfstate.backup" ]; then
    m=$(_state_json "$dir/terraform.tfstate.backup" '[.resources[] | select((.mode // "managed") == "managed")] | length') || exit 1
    [ "$m" = 0 ] || die "$dir has only a state backup (terraform.tfstate.backup) with $m managed resource(s) and no terraform.tfstate. Restore it (copy it to terraform.tfstate) before anything else."
  fi
  if [ -f "$dir/.terraform/environment" ]; then
    w=$(cat "$dir/.terraform/environment")
    [ "$w" = default ] || die "the drill directory selected the Terraform workspace '$w'; the drills use the default workspace only."
  fi
}
drill_guard

bucket_exists() { # 0 exists, 1 missing; dies when it cannot tell
  local o rc=0
  o=$(aws_a s3api head-bucket --bucket "$BUCKET" 2>&1) || rc=$?
  [ "$rc" -eq 0 ] && return 0
  case "$o" in *404*|*"Not Found"*) return 1 ;; *) die "cannot tell whether bucket $BUCKET exists (it may belong to someone else): $o" ;; esac
}

write_backend_cfg() { # sets CFG
  local out_dir
  out_dir=$(lab_out_dir) || exit 1
  CFG=$out_dir/day1-lock.backend.hcl
  ( umask 077
    {
      echo "bucket              = \"$BUCKET\""
      echo "key                 = \"$KEY\""
      echo "region              = \"$REGION\""
      echo "profile             = \"$PROFILE_A\""
      echo "use_lockfile        = true"
      echo "allowed_account_ids = [\"$ACCOUNT_A_ID\"]"
    } > "$CFG" ) || die "cannot write $CFG"
}

case "$which:$sub" in
  lock:bucket-create)
    if bucket_exists; then ok "bucket $BUCKET already exists."; exit 0; fi
    aws_a s3api create-bucket --bucket "$BUCKET" --create-bucket-configuration "LocationConstraint=$REGION" || exit 1
    aws_a s3api put-public-access-block --bucket "$BUCKET" \
      --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true || exit 1
    ok "bucket $BUCKET created (no versioning: this drill state is disposable; real state buckets should have it). Cost: not priced here, check; delete it in the teardown."
    exit 0 ;;
  lock:bucket-delete)
    if ! bucket_exists; then ok "bucket $BUCKET is already gone; nothing to do."; exit 0; fi
    echo "This EMPTIES and deletes s3://$BUCKET (only the drill's state lives there)." >&2
    confirm "Delete bucket $BUCKET and everything in it?" || die "not confirmed; nothing changed."
    aws_a s3 rm "s3://$BUCKET" --recursive || exit 1
    aws_a s3api delete-bucket --bucket "$BUCKET" || exit 1
    ok "bucket $BUCKET deleted."
    exit 0 ;;
  import:init|import:validate|import:state|import:output|import:plan|import:apply|import:destroy) ;;
  lock:init|lock:state|lock:plan|lock:apply|lock:destroy) ;;
  *) usage >&2; die "unknown subcommand '$sub' for '$which'" ;;
esac

TFARGS=("$@")
vars=()
if [ "$which" = import ]; then
  case "$sub" in plan|apply|destroy)
    vars=(-var "profile=$PROFILE_A" -var "account_id=$ACCOUNT_A_ID" -var "role_name=$NAME_PREFIX-d1-imported") ;;
  esac
fi

if [ "$which" = lock ]; then
  if [ "$sub" != init ]; then
    # a missing bucket means the drill is not set up (or already torn down): say so instead of a backend error
    bucket_exists || { if [ "$sub" = destroy ]; then ok "bucket $BUCKET is gone, so there is no drill state to destroy."; exit 0; fi; die "bucket $BUCKET does not exist. Run: ./day01/drill-tf.sh lock bucket-create, then lock init"; }
  fi
  # always (re)write the backend file from lab.env and init: a changed lab.env is used, never a cached profile
  write_backend_cfg
  initflags=(); for a in "$@"; do [ "$a" = -no-color ] && initflags=(-no-color); done
  initout=$(terraform -chdir="$dir" init -input=false -reconfigure -backend-config="$CFG" ${initflags[@]+"${initflags[@]}"} 2>&1) || { printf '%s\n' "$initout" >&2; die "terraform init failed in the lock drill"; }
  [ "$sub" != init ] || { printf '%s\n' "$initout"; exit 0; }
else
  if [ "$sub" != init ] && [ ! -d "$dir/.terraform" ]; then
    initout=$(terraform -chdir="$dir" init -input=false 2>&1) || { printf '%s\n' "$initout" >&2; die "terraform init failed in the import drill"; }
  fi
fi

if [ "$sub" = state ]; then exec terraform -chdir="$dir" state list; fi
if [ "$sub" = init ]; then exec terraform -chdir="$dir" init -input=false ${TFARGS[@]+"${TFARGS[@]}"}; fi
exec terraform -chdir="$dir" "$sub" ${vars[@]+"${vars[@]}"} ${TFARGS[@]+"${TFARGS[@]}"}
