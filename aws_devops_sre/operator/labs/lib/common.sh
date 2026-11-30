# shellcheck shell=bash
# Shared helpers for operator labs. Source this file; works on bash 3.2.
#
# RULES FOR CALLERS (Tasks 8-9 read this):
#  * `die` calls `exit 1`. Inside $(...) it only ends the substitution, so NEVER write
#    `local x=$(aws_a ...)`, `echo "$(target k)"` or other inline substitutions you rely on
#    for failure. Assign first, then check:   x=$(target k) || exit 1
#  * Call `require_region` then `require_account A|B` in the SAME shell (not a subshell or
#    pipeline) before ANY aws_a / aws_b / aws_use1 call. The wrappers refuse every call
#    (reads included: some reads mint credentials or secrets) until it has passed.
#
# lab.env is parsed as KEY=VALUE against a key whitelist; it is never sourced or evaluated.

# Never trust these from the caller's environment.
LABS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LAB_ENV_LOADED=
_VERIFIED_A=
_VERIFIED_B=
# Overridable on purpose (tests, and the capstone's own layers):
LAB_ENV_FILE=${LAB_ENV_FILE:-$LABS_DIR/lab.env}
LAYERS_DIR=${LAYERS_DIR:-$LABS_DIR/layers}
FAULT_TARGETS_FILE=${FAULT_TARGETS_FILE:-$LABS_DIR/fault-targets.json}

die() { echo "ERROR: $*" >&2; exit 1; }
ok()  { echo "OK: $*"; }
warn() { echo "WARN: $*" >&2; }
# confirm reads one line from stdin: y/yes proceeds. There is no skip switch.
confirm() {
  local ans
  printf '%s [y/N] ' "$1" >&2
  read -r ans || return 1
  case "$ans" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

_LAB_KEYS=" ACCOUNT_A_ID ACCOUNT_B_ID PROFILE_A PROFILE_B REGION NAME_PREFIX MY_IP_CIDR DOMAIN_NAME ENABLE_ACCOUNT_B STATE_DIR "

_trim() { # _trim VALUE -> trimmed on stdout
  local v=$1
  v=${v#"${v%%[![:space:]]*}"}
  v=${v%"${v##*[![:space:]]}"}
  printf '%s' "$v"
}

load_env() {
  _VERIFIED_A=; _VERIFIED_B=   # a reload invalidates any earlier verification
  [ -f "$LAB_ENV_FILE" ] || die "lab.env not found at $LAB_ENV_FILE. Fix: cp labs/lab.env.example labs/lab.env and fill it in."
  local line key val rawv n=0
  ACCOUNT_A_ID=; ACCOUNT_B_ID=; PROFILE_A=; PROFILE_B=; MY_IP_CIDR=; DOMAIN_NAME=
  REGION=ap-southeast-1; NAME_PREFIX=opslab; ENABLE_ACCOUNT_B=false; STATE_DIR=
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n+1))
    line=${line%$'\r'}
    line=$(_trim "$line")
    case "$line" in ''|'#'*) continue ;; esac
    case "$line" in
      [A-Z_]*=*) ;;
      *) warn "lab.env line $n ignored (not KEY=VALUE): $line"; continue ;;
    esac
    key=${line%%=*}; val=${line#*=}
    case "$key" in *[!A-Z0-9_]*) warn "lab.env line $n ignored (bad key): $key"; continue ;; esac
    case "$_LAB_KEYS" in *" $key "*) ;; *) warn "lab.env line $n: ignoring unknown key $key"; continue ;; esac
    rawv=$val; val=$(_trim "$val")
    # "KEY= # comment": whitespace then '#' means an empty value with a comment, never the value "# comment"
    case "$rawv" in [[:space:]]*) case "$val" in '#'*) val= ;; esac ;; esac
    case "$val" in
      \"*|\'*) ;;
      *[[:space:]]\#*) val=$(_trim "${val%%[[:space:]]#*}") ;;   # strip a trailing " # comment"
    esac
    case "$val" in
      \"*\") val=${val#\"}; val=${val%\"} ;;
      \'*\') val=${val#\'}; val=${val%\'} ;;
    esac
    # literal $HOME / ~ prefix only; no eval
    case "$val" in
      '$HOME'|'$HOME/'*) val=$HOME${val#'$HOME'} ;;
      '${HOME}'|'${HOME}/'*) val=$HOME${val#'${HOME}'} ;;
      '~'|'~/'*) val=$HOME${val#'~'} ;;
    esac
    printf -v "$key" '%s' "$val"
  done < "$LAB_ENV_FILE"
  case "$ENABLE_ACCOUNT_B" in true|false) ;; *) die "ENABLE_ACCOUNT_B must be exactly true or false (got '$ENABLE_ACCOUNT_B'); no trailing comments." ;; esac
  [ -n "$STATE_DIR" ] || STATE_DIR=$HOME/.opslab
  # spelled out, not [a-z]: ranges follow the locale in bash 3.2
  case "$NAME_PREFIX" in
    [abcdefghijklmnopqrstuvwxyz]?*) ;;
    *) die "NAME_PREFIX '$NAME_PREFIX' in lab.env must start with a lower-case letter and have 2 to 16 characters." ;;
  esac
  case "$NAME_PREFIX" in *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) die "NAME_PREFIX '$NAME_PREFIX' in lab.env may use lower-case letters, digits and - only." ;; esac
  [ "${#NAME_PREFIX}" -le 16 ] || die "NAME_PREFIX '$NAME_PREFIX' in lab.env is longer than 16 characters (load balancer names would not fit)."
  LAB_ENV_LOADED=1
  export ACCOUNT_A_ID ACCOUNT_B_ID PROFILE_A PROFILE_B REGION NAME_PREFIX MY_IP_CIDR DOMAIN_NAME ENABLE_ACCOUNT_B STATE_DIR
}

_need_env() { [ "$LAB_ENV_LOADED" = 1 ] || load_env; }

require_region() {
  _need_env
  [ "$REGION" = ap-southeast-1 ] || die "REGION=$REGION in lab.env; this course runs in ap-southeast-1 only. Fix lab.env."
}

# _aws_exec PROFILE REGION args... : the only place `aws` is run. Neutralises ambient endpoint
# overrides and the pager so STS and later calls hit the same API.
_aws_exec() {
  local IFS=$' \t\n'
  local prof=$1 region=$2 v; shift 2
  local envs=()
  for v in $(compgen -v AWS_ENDPOINT_URL); do envs+=(-u "$v"); done
  env ${envs[@]+"${envs[@]}"} AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true AWS_PAGER= \
    aws --profile "$prof" --region "$region" "$@"
}

# Does this argument try to override the verified identity or target? Includes argparse
# abbreviations: "--prof", "--profil=x", "--reg", "--endpoint-url". Other options such as
# --priority, --principal, --price-class, --registry-ids are fine.
_overrides_identity() {
  local a=$1 name t
  case "$a" in --*) ;; *) return 1 ;; esac
  name=${a%%=*}
  [ "${#name}" -ge 3 ] || return 1
  for t in --profile --region --endpoint-url; do
    [ "${t#"$name"}" != "$t" ] && return 0     # name is a prefix of (or equal to) t
  done
  t=--no-sign-request
  [ "${#name}" -ge 8 ] && [ "${t#"$name"}" != "$t" ] && return 0   # --no-sig... abbreviations
  return 1
}

# _aws_guard WHICH PROFILE ACCOUNT_ID REGION_FOR_CALL VERIFIED args... : validates, then runs.
# VERIFIED must equal "profile:account:REGION" as stored by require_account; empty never matches.
_aws_guard() {
  local which=$1 prof=$2 acct=$3 region=$4 verified=$5 a; shift 5
  [ -n "$prof" ] || die "PROFILE_$which is empty (lab.env not filled in); refusing to fall back to the default identity."
  [ -n "$region" ] || die "REGION is empty."
  [ -n "$verified" ] && [ "$verified" = "$prof:$acct:$REGION" ] \
    || die "refusing 'aws $*': run require_account $which in this shell first (not inside a subshell or pipeline)."
  [ $# -ge 2 ] || die "aws wrapper needs: SERVICE VERB [args]"
  case "$1" in -*) die "put SERVICE first; global options are set by the wrapper" ;; esac
  for a in "$@"; do
    if _overrides_identity "$a"; then die "argument '$a' would override the verified profile, region or endpoint; not allowed"; fi
  done
  _aws_exec "$prof" "$region" "$@"
}

aws_a()    { _need_env; _aws_guard A "$PROFILE_A" "$ACCOUNT_A_ID" "$REGION" "$_VERIFIED_A" "$@"; }
aws_use1() { _need_env; _aws_guard A "$PROFILE_A" "$ACCOUNT_A_ID" us-east-1 "$_VERIFIED_A" "$@"; }   # account A, us-east-1
aws_b() {
  _need_env
  [ "$ENABLE_ACCOUNT_B" = true ] || die "ENABLE_ACCOUNT_B=false in lab.env; aws_b is disabled."
  _aws_guard B "$PROFILE_B" "$ACCOUNT_B_ID" "$REGION" "$_VERIFIED_B" "$@"
}

# Account B, us-east-1: guarded exactly like aws_use1 but with B's profile and verification.
aws_b_use1() {
  _need_env
  [ "$ENABLE_ACCOUNT_B" = true ] || die "ENABLE_ACCOUNT_B=false in lab.env; aws_b_use1 is disabled."
  _aws_guard B "$PROFILE_B" "$ACCOUNT_B_ID" us-east-1 "$_VERIFIED_B" "$@"
}

require_account() {
  _need_env
  local which=${1:-} want prof out got
  case "$which" in A) _VERIFIED_A= ;; B) _VERIFIED_B= ;; esac   # a failed re-check un-verifies
  case "$which" in
    A) want=$ACCOUNT_A_ID; prof=$PROFILE_A ;;
    B)
      [ "$ENABLE_ACCOUNT_B" = true ] || die "ENABLE_ACCOUNT_B=false in lab.env; account B is not enabled (Days 7-9 need it)."
      want=$ACCOUNT_B_ID; prof=$PROFILE_B ;;
    *) die "require_account needs A or B" ;;
  esac
  case "$want" in
    111111111111|222222222222|'') die "lab.env not filled in: ACCOUNT_${which}_ID is still a placeholder." ;;
  esac
  case "$want" in
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;;
    *) die "ACCOUNT_${which}_ID must be exactly 12 digits." ;;
  esac
  [ -n "$prof" ] || die "lab.env not filled in: PROFILE_${which} is empty."
  if [ "$which" = B ]; then
    [ "$ACCOUNT_A_ID" != "$ACCOUNT_B_ID" ] || die "ACCOUNT_A_ID and ACCOUNT_B_ID are identical; B must be a different account."
    [ "$PROFILE_A" != "$PROFILE_B" ] || die "PROFILE_A and PROFILE_B are identical; B needs its own profile."
  fi
  # Same profile, region and environment treatment as the wrappers use next.
  out=$(_aws_exec "$prof" "$REGION" sts get-caller-identity --query Account --output text 2>&1) \
    || die "could not verify account $which with profile '$prof': $out"
  got=${out##*$'\n'}   # ignore CLI warnings printed before the value
  case "$got" in
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;;
    *) die "could not read an account id from sts for profile '$prof': $out" ;;
  esac
  [ "$got" = "$want" ] || die "profile '$prof' is account $got but lab.env says $which is $want. Refusing before any change. Fix PROFILE_$which or log in to the right account."
  if [ "$which" = A ]; then _VERIFIED_A=$prof:$want:$REGION; else _VERIFIED_B=$prof:$want:$REGION; fi
}

# tf_out LAYER NAME -> value (string raw, others compact JSON); output absent or null -> "null".
# Dies (rc 1, nothing on stdout) when it cannot check: bad layer, no terraform, no jq, corrupt state.
# Call as:  v=$(tf_out base vpc_a_id) || exit 1
tf_out() {
  [ $# -eq 2 ] || die "usage: tf_out LAYER NAME"
  local dir=$LAYERS_DIR/$1 all
  [ -d "$dir" ] || die "tf_out: layer directory not found: $dir"
  command -v terraform >/dev/null 2>&1 || die "tf_out: terraform not found on PATH"
  command -v jq >/dev/null 2>&1 || die "tf_out: jq not found on PATH"
  all=$(terraform -chdir="$dir" output -json 2>/dev/null) || die "tf_out: 'terraform output' failed in layer '$1' (corrupt state or uninitialised?); cannot tell absent from unknown"
  printf '%s' "$all" | jq -er --arg k "$2" \
    'if (type == "object") then ((.[$k].value) as $v | if $v == null then "null" elif ($v|type) == "string" then $v else ($v|tojson) end) else error("not an object") end' \
    || die "tf_out: could not parse terraform output for layer '$1'"
}

# target KEY -> value from fault-targets.json (strings raw, arrays/objects compact JSON).
# Dies when the file or the key is missing or null; prints nothing in that case.
# Call as:  v=$(target KEY) || exit 1
target() {
  [ $# -eq 1 ] || die "usage: target KEY"
  [ -f "$FAULT_TARGETS_FILE" ] || die "fault-targets.json not found at $FAULT_TARGETS_FILE"
  command -v jq >/dev/null 2>&1 || die "target: jq not found on PATH"
  local out
  out=$(jq -rc --arg k "$1" 'if has($k) and .[$k] != null then .[$k] else empty end' "$FAULT_TARGETS_FILE") \
    || die "fault-targets.json is not valid JSON object"
  [ -n "$out" ] || die "no target '$1' in fault-targets.json"
  printf '%s\n' "$out"
}

