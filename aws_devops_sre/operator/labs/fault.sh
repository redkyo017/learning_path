#!/usr/bin/env bash
# Blind drills. Usage:
#   fault.sh targets                 numbers and day ranges only
#   fault.sh random --days X-Y [-y]  choose one that fits the days and the current state, apply it, print no number
#   fault.sh restore                 put back the value that was saved before the change
#   fault.sh forget                  drop the record of a change whose object is gone (touches nothing in AWS)
#   fault.sh reveal                  show the number and its SOLUTION section (asks first)
# Each faults/NN.sh also works alone: inject [-y] | restore | check.
# Reading faults/*.sh, fault-targets.json or the files in STATE_DIR shows what was changed and spoils the drill.
set -euo pipefail
FL_HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$FL_HERE/lib/common.sh"
# shellcheck source=lib/days.sh
. "$FL_HERE/lib/days.sh"
umask 077

# ---------------------------------------------------------------- helpers shared by faults/NN.sh
FL_SLEEP=${FL_SLEEP:-5}

fl_paths() { REC=$STATE_DIR/hold.json; LAST=$STATE_DIR/last; TRACE=$STATE_DIR/trace; }
fl_canon() { printf '%s' "$1" | jq -S -c .; }
fl_mkstate() { mkdir -p "$STATE_DIR"; chmod 700 "$STATE_DIR"; }
fl_present() { [ -e "$REC" ] || [ -L "$REC" ]; }
FL_STUCK="If nothing is really active, drop the record with ./fault.sh forget (it touches nothing in AWS)."

# fl_has_prefix NAME : the name belongs to this lab (NAME_PREFIX, then end, '-' or ' ')
fl_has_prefix() {
  case "$1" in
    "$NAME_PREFIX"|"$NAME_PREFIX"-*|"$NAME_PREFIX"\ *) return 0 ;;
  esac
  return 1
}
# fl_prefix_check HANDLE : every name the script lists for the target must carry the prefix
fl_prefix_check() { # HANDLE [quiet]
  local names n
  names=$(f_names "$1") || die "could not read the target's name; nothing was changed. ${2:+$FL_STUCK}"
  [ -n "$names" ] || die "the target has no name to check against NAME_PREFIX; nothing was changed."
  while IFS= read -r n; do
    if ! fl_has_prefix "$n"; then
      if [ "${2:-}" = quiet ]; then die "a target of the recorded change does not belong to this lab (NAME_PREFIX). Nothing was changed. $FL_STUCK"; fi
      die "a target ('$n') does not carry NAME_PREFIX '$NAME_PREFIX'. The labs and the capstone must use the same NAME_PREFIX (lab.env). Nothing was changed."
    fi
  done <<EOT
$names
EOT
}

# tgt KEY HINT -> value of fault-targets.json. "@layer:output" is read from that layer's outputs;
# null means the layer or toggle is not there yet and HINT names the day and command.
tgt() {
  local v ref layer out
  v=$(target "$1") || exit 1
  case "$v" in
    @*:*)
      ref=${v#@}; layer=${ref%%:*}; out=${ref#*:}
      v=$(tf_out "$layer" "$out") || exit 1
      [ "$v" != null ] || die "this needs ${2:-the $layer layer}. Nothing was changed."
      ;;
  esac
  printf '%s' "$v"
}

fl_aws() { local w=$1; shift; case "$w" in b) aws_b "$@" ;; u) aws_use1 "$@" ;; *) aws_a "$@" ;; esac; }

# fl_call WHICH args... : output in FL_OUT. rc 0 ok, rc 3 the API says the object does not exist, rc 1 other failure.
fl_call() {
  local w=$1 ef rc; shift
  fl_mkstate
  ef=$STATE_DIR/.e.$$
  FL_OUT=$(fl_aws "$w" "$@" 2>"$ef") && rc=0 || rc=$?
  if [ "$rc" -ne 0 ]; then
    if /usr/bin/grep -Eq 'NotFound|NoSuchEntity|NoSuchDistribution|WAFNonexistentItem|does not exist|ResourceNotFound' "$ef"; then rc=3
    else cat "$ef" >&2; rc=1; fi
  fi
  rm -f "$ef"
  return "$rc"
}

# --- security group rules (handle {group, rule}; state = the rule without its id)
fl_sgr_read() { # WHICH HANDLE
  local g r s
  g=$(printf '%s' "$2" | jq -r .group); r=$(printf '%s' "$2" | jq -r .rule)
  fl_call "$1" ec2 describe-security-group-rules --filters "Name=group-id,Values=$g" --output json || return $?
  s=$(printf '%s' "$FL_OUT" | jq -c --arg r "$r" '[.SecurityGroupRules[] | select(.SecurityGroupRuleId == $r)][0] // empty | {p:.IpProtocol,f:.FromPort,t:.ToPort,cidr:(.CidrIpv4 // null),pl:(.PrefixListId // null),ref:(.ReferencedGroupInfo.GroupId // null),desc:(.Description // null)}') || return 1
  [ -n "$s" ] || return 3
  printf '%s\n' "$s"
}
fl_sgr_put() { # WHICH HANDLE STATE
  local g r req
  g=$(printf '%s' "$2" | jq -r .group); r=$(printf '%s' "$2" | jq -r .rule)
  req=$(printf '%s' "$3" | jq -c --arg r "$r" '[{SecurityGroupRuleId:$r, SecurityGroupRule:({IpProtocol:.p,FromPort:.f,ToPort:.t,CidrIpv4:.cidr,PrefixListId:.pl,ReferencedGroupId:.ref,Description:.desc} | with_entries(select(.value != null)))}]') || return 1
  fl_aws "$1" ec2 modify-security-group-rules --group-id "$g" --security-group-rules "$req" --output json > /dev/null
}
fl_sgr_extra() { # WHICH HANDLE
  local g r
  g=$(printf '%s' "$2" | jq -r .group); r=$(printf '%s' "$2" | jq -r .rule)
  fl_call "$1" ec2 describe-security-group-rules --filters "Name=group-id,Values=$g" --output json || return 1
  printf '%s' "$FL_OUT" | jq -c --arg r "$r" '[.SecurityGroupRules[] | select(.SecurityGroupRuleId == $r)][0]'
}
fl_sg_name() { # WHICH GROUP -> group name
  fl_call "$1" ec2 describe-security-groups --group-ids "$2" --output json || return $?
  printf '%s\n' "$FL_OUT" | jq -r '.SecurityGroups[0].GroupName // empty'
}

# --- ECS service task definition (handle {c, s}; state {td})
fl_ecs_read() {
  local c s t
  c=$(printf '%s' "$1" | jq -r .c); s=$(printf '%s' "$1" | jq -r .s)
  fl_call a ecs describe-services --cluster "$c" --services "$s" --output json || return $?
  t=$(printf '%s' "$FL_OUT" | jq -r '.services[0] | select(.status == "ACTIVE") | .taskDefinition // empty') || return 1
  [ -n "$t" ] || return 3
  jq -nc --arg t "$t" '{td:$t}'
}
fl_ecs_put() { # HANDLE STATE
  local c s t
  c=$(printf '%s' "$1" | jq -r .c); s=$(printf '%s' "$1" | jq -r .s); t=$(printf '%s' "$2" | jq -r .td)
  aws_a ecs update-service --cluster "$c" --service "$s" --task-definition "$t" --output json > /dev/null
}
fl_ecs_names() { printf '%s\n%s\n' "$(printf '%s' "$1" | jq -r .c)" "$(printf '%s' "$1" | jq -r .s)"; }
# fl_td_clone ARN ENV_FILTER -> ARN of a new revision whose container "app" environment went through the jq filter
fl_td_clone() {
  local body out
  fl_call a ecs describe-task-definition --task-definition "$1" --output json || return 1
  printf '%s' "$FL_OUT" | jq -e '.taskDefinition.containerDefinitions | map(.name) | index("app")' > /dev/null || die "the task definition has no container named app; nothing was changed."
  body=$(printf '%s' "$FL_OUT" | jq -c "
    .taskDefinition
    | del(.taskDefinitionArn,.revision,.status,.requiresAttributes,.compatibilities,.registeredAt,.registeredBy,.deregisteredAt)
    | .containerDefinitions |= map(if .name == \"app\" then .environment = ((.environment // []) | $2) else . end)") || return 1
  if [ "$(printf '%s' "$FL_OUT" | jq -S -c '.taskDefinition.containerDefinitions | map(.environment |= ((. // []) | sort_by(.name)))')" = "$(printf '%s' "$body" | jq -S -c '.containerDefinitions | map(.environment |= ((. // []) | sort_by(.name)))')" ]; then
    die "already in the state this would produce; nothing was changed."
  fi
  [ -z "${FL_DRY:-}" ] || { echo "dry-run"; return 0; }
  out=$(aws_a ecs register-task-definition --cli-input-json "$body" --output json) || return 1
  printf '%s' "$out" | jq -r '.taskDefinition.taskDefinitionArn'
}

# --- CloudFront default behaviour field (handle {dist}; state {v}, v null when the key is absent)
fl_cf_read() { # HANDLE FIELD
  fl_call a cloudfront get-distribution-config --id "$(printf '%s' "$1" | jq -r .dist)" --output json || return $?
  printf '%s' "$FL_OUT" | jq -c --arg k "$2" '{v: (.DistributionConfig.DefaultCacheBehavior[$k] // null)}'
}
fl_cf_put() { # HANDLE FIELD STATE
  local d etag cfg isnull v
  d=$(printf '%s' "$1" | jq -r .dist); isnull=$(printf '%s' "$3" | jq -r '.v == null'); v=$(printf '%s' "$3" | jq -r '.v // ""')
  fl_call a cloudfront get-distribution-config --id "$d" --output json || return 1
  etag=$(printf '%s' "$FL_OUT" | jq -r .ETag) || return 1
  if [ "$isnull" = true ]; then
    cfg=$(printf '%s' "$FL_OUT" | jq -c --arg k "$2" '.DistributionConfig | del(.DefaultCacheBehavior[$k])') || return 1
  else
    cfg=$(printf '%s' "$FL_OUT" | jq -c --arg k "$2" --arg v "$v" '.DistributionConfig | .DefaultCacheBehavior[$k] = $v') || return 1
  fi
  aws_a cloudfront update-distribution --id "$d" --if-match "$etag" --distribution-config "$cfg" --output json > /dev/null
}
fl_cf_extra() { # HANDLE -> {etag, config}
  fl_call a cloudfront get-distribution-config --id "$(printf '%s' "$1" | jq -r .dist)" --output json || return 1
  printf '%s' "$FL_OUT" | jq -c '{etag: .ETag, config: .DistributionConfig}'
}
fl_cf_names() { # HANDLE -> the distribution comment; refuses unsupported setups
  fl_call a cloudfront get-distribution-config --id "$(printf '%s' "$1" | jq -r .dist)" --output json || return 1
  printf '%s' "$FL_OUT" | jq -e '.DistributionConfig.DefaultCacheBehavior.ForwardedValues == null' > /dev/null || die "the target is not in the state this needs. Nothing was changed."
  printf '%s\n' "$FL_OUT" | jq -r '.DistributionConfig.Comment // empty'
}

# ---------------------------------------------------------------- the common flow
fl_sides() {
  case "$F_SIDE" in B|AB) [ "$ENABLE_ACCOUNT_B" = true ] || die "this needs account B: ENABLE_ACCOUNT_B=true in lab.env (Days 7-9). Nothing was changed." ;; esac
  case "$F_SIDE" in
    A) require_account A ;;
    B) require_account B ;;
    AB) require_account A; require_account B ;;
  esac
}
fl_account_text() {
  case "$F_SIDE" in
    A) printf 'account %s' "$ACCOUNT_A_ID" ;;
    B) printf 'account %s' "$ACCOUNT_B_ID" ;;
    AB) printf 'accounts %s and %s' "$ACCOUNT_A_ID" "$ACCOUNT_B_ID" ;;
  esac
}
# Valid record: a regular file (not a link) with the expected shape.
fl_rec_ok() {
  [ -f "$REC" ] && [ ! -L "$REC" ] || return 1
  jq -e '(.fault | type == "string") and (.fault | test("^(0[1-9]|1[0-4])$")) and ((.side // "") | IN("A","B","AB"))
         and (.a | type == "string") and (.b | type == "string")
         and (.handle | type == "object" and length > 0) and (.orig | type == "object" and length > 0) and (.new | type == "object" and length > 0)' "$REC" > /dev/null 2>&1
}
fl_save() { # HANDLE ORIG NEW EXTRA : creates the record, never replaces one
  local tmp size
  fl_mkstate
  tmp=$STATE_DIR/.w.$$
  jq -n --arg id "$F_ID" --arg side "$F_SIDE" --arg a "$ACCOUNT_A_ID" --arg b "$ACCOUNT_B_ID" \
    --argjson handle "$1" --argjson orig "$2" --argjson new "$3" --argjson extra "$4" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{fault:$id, side:$side, a:$a, b:$b, handle:$handle, orig:$orig, new:$new, extra:$extra, saved_at:$at}' > "$tmp"
  size=$(wc -c < "$tmp" | tr -d ' ')
  [ "$size" -ge 65536 ] || head -c $((65536 - size)) /dev/zero | tr '\0' ' ' >> "$tmp"   # same size whatever was saved
  chmod 600 "$tmp"
  if ! ln "$tmp" "$REC" 2> /dev/null; then rm -f "$tmp"; die "a change is already active (or became active a moment ago). Nothing was changed."; fi
  rm -f "$tmp"
  printf '%s\n' "$F_ID" > "$tmp"; chmod 600 "$tmp"; mv -f "$tmp" "$LAST"
}
# fl_wait HANDLE WANT : the read-back may lag behind the API call; poll.
fl_wait() {
  local n=0 max=${FL_TRIES:-${F_TRIES:-24}} cur rc
  while :; do
    cur=$(f_read "$1") && rc=0 || rc=$?
    if [ "$rc" -eq 0 ] && [ "$(fl_canon "$cur")" = "$(fl_canon "$2")" ]; then return 0; fi
    n=$((n+1)); [ "$n" -lt "$max" ] || return 1
    sleep "$FL_SLEEP"
  done
}

fault_main() {
  local mode=${1:-} yes=0 a handle orig new want extra cur rc alt side
  [ $# -eq 0 ] || shift
  for a in "$@"; do
    case "$a" in -y) yes=1 ;; *) die "unknown argument '$a'" ;; esac
  done
  F_ID=$(basename "$0" .sh)
  F_SIDE=$(sed -n 's/^# SIDE: //p' "$0" | head -1)
  case "$F_SIDE" in A|B|AB) ;; *) die "script header lacks a valid SIDE line" ;; esac
  case "$mode" in inject|restore|check) ;; *) echo "usage: $F_ID.sh inject [-y] | restore | check" >&2; exit 2 ;; esac
  load_env; lab_clean_env; require_region; fl_paths
  [ "$mode" = check ] || unset FL_DRY

  if [ "$mode" = restore ]; then
    if ! fl_present; then echo "Nothing to restore: no change is recorded."; exit 0; fi
    fl_rec_ok || die "the record is unreadable or was not made by this tool. $FL_STUCK"
    [ "$(jq -r .fault "$REC")" = "$F_ID" ] || die "the recorded change belongs to a different script; use ./fault.sh restore."
    case "$F_SIDE" in
      A) [ "$(jq -r .a "$REC")" = "$ACCOUNT_A_ID" ] || side=bad ;;
      B) [ "$(jq -r .b "$REC")" = "$ACCOUNT_B_ID" ] || side=bad ;;
      AB) { [ "$(jq -r .a "$REC")" = "$ACCOUNT_A_ID" ] && [ "$(jq -r .b "$REC")" = "$ACCOUNT_B_ID" ]; } || side=bad ;;
    esac
    [ "${side:-}" != bad ] || die "the account id in lab.env differs from the one recorded with the change; fix lab.env. Nothing was changed."
    ( fl_sides ) > /dev/null 2>&1 || die "lab.env or the logins do not match what the record needs. Fix them. $FL_STUCK"
    fl_sides 2> /dev/null
    handle=$(jq -c .handle "$REC"); orig=$(jq -c .orig "$REC"); new=$(jq -c .new "$REC")
    cur=$(f_read "$handle") && rc=0 || rc=$?
    if [ "$rc" -eq 3 ]; then
      alt=$( (f_init && f_locate) 2>/dev/null ) || alt=
      [ -n "$alt" ] || die "the object recorded for this change no longer exists and could not be found again. Nothing was changed. $FL_STUCK"
      handle=$alt
      cur=$(f_read "$handle") && rc=0 || rc=$?
      [ "$rc" -ne 3 ] || die "the object recorded for this change no longer exists. Nothing was changed. $FL_STUCK"
    fi
    [ "$rc" -eq 0 ] || die "could not read the current value; nothing was changed. If it keeps failing: $FL_STUCK"
    fl_prefix_check "$handle" quiet
    if [ "$(fl_canon "$cur")" = "$(fl_canon "$orig")" ]; then
      rm -f "$REC"
      ok "already at the saved value (something else may have put it back); nothing to change. Record removed."
      exit 0
    fi
    if [ "$(fl_canon "$cur")" = "$(fl_canon "$new")" ]; then want=$orig
    elif [ "$(type -t f_third)" = function ] && want=$(f_third "$cur" "$orig" "$new"); then :
    else
      die "the current value is neither the saved original nor the value this change wrote: something else changed it afterwards. Not overwriting it. Compare it yourself, then run ./fault.sh forget to drop the record."
    fi
    f_put "$handle" "$want" || die "the call failed; the record is kept, run restore again"
    fl_wait "$handle" "$want" || die "the restored value is not visible; the record is kept, run restore again in a minute"
    rm -f "$REC"
    ok "restored the saved value."
    exit 0
  fi

  fl_sides
  if [ "$mode" = inject ] && fl_present; then
    die "a change is already active (or a record is left over). Run ./fault.sh restore first; $FL_STUCK"
  fi
  f_init
  handle=$(f_locate) || exit 1
  fl_prefix_check "$handle"
  orig=$(f_read "$handle") || die "could not read the current value; nothing was changed"
  if [ "$mode" = check ]; then
    new=$(FL_DRY=1 f_make "$orig" "$handle") || exit 1
    [ "$(fl_canon "$new")" != "$(fl_canon "$orig")" ] || exit 1
    exit 0
  fi
  if [ "$yes" != 1 ]; then
    confirm "Apply change $F_ID in $(fl_account_text), $REGION?" || die "not confirmed; nothing was changed"
  fi
  # the world may have moved while the question was open: look again, and only then save
  fl_present && die "a change became active while waiting. Nothing was changed."
  cur=$(f_read "$handle") || die "could not read the current value; nothing was changed"
  orig=$cur
  extra=null
  if [ "$(type -t f_extra)" = function ]; then extra=$(f_extra "$handle") || die "could not read the extra record data; nothing was changed"; fi
  new=$(f_make "$orig" "$handle") || die "preparing the change failed; nothing was changed"
  [ "$(fl_canon "$new")" != "$(fl_canon "$orig")" ] || die "already in the state this would produce; nothing was changed."
  fl_save "$handle" "$orig" "$new" "$extra"
  trap 'rc=$?; [ "$rc" -eq 0 ] || echo "Stopped after the value was saved. Run ./fault.sh restore to put it back." >&2' EXIT
  f_put "$handle" "$new" || die "the call failed"
  fl_wait "$handle" "$new" || die "the read-back differs from what was applied"
  trap - EXIT
  if [ -n "${FAULT_BLIND:-}" ]; then ok "applied."; else ok "applied in $(fl_account_text). ${F_WAIT:-}"; fi
}

# ---------------------------------------------------------------- command line
fl_days_of() { sed -n 's/^# DAYS: //p' "$1" | head -1; }
fl_side_of() { sed -n 's/^# SIDE: //p' "$1" | head -1; }
fl_needs_of() { sed -n 's/^# NEEDS: //p' "$1" | head -1; }
fl_failed() { echo "The change did not complete. Running ./fault.sh restore is safe: it puts back whatever was saved and says so if nothing was. The details are in $STATE_DIR/trace (reading it may reveal the cause)."; }

fl_main() {
  local cmd=${1:-} f n d lo hi X Y days= yes=0 list c i pick cand next rc hasb=0 accts out
  [ $# -eq 0 ] || shift
  case "$cmd" in
    targets)
      for f in "$FL_HERE"/faults/[0-9][0-9].sh; do
        printf '%s %s\n' "$(basename "$f" .sh)" "$(fl_days_of "$f")"
      done ;;
    random)
      while [ $# -gt 0 ]; do
        case "$1" in
          --days) [ $# -ge 2 ] || die "--days needs X-Y"; days=$2; shift 2 ;;
          -y) yes=1; shift ;;
          *) die "unknown argument '$1'" ;;
        esac
      done
      case "$days" in [0-9]-[0-9]) ;; *) die "usage: fault.sh random --days X-Y (single digits, e.g. 2-6)" ;; esac
      X=${days%-*}; Y=${days#*-}
      [ "$X" -le "$Y" ] || die "--days X-Y needs X <= Y"
      load_env; lab_clean_env; require_region; fl_paths; require_account A
      if fl_present; then die "a change is already active. Run ./fault.sh restore first; $FL_STUCK"; fi
      list=
      for f in "$FL_HERE"/faults/[0-9][0-9].sh; do
        n=$(basename "$f" .sh)
        [ -z "${FAULT_ONLY:-}" ] || [ "$FAULT_ONLY" = "$n" ] || continue
        d=$(fl_days_of "$f"); lo=${d%-*}; hi=${d#*-}
        [ "$lo" -le "$Y" ] && [ "$hi" -ge "$X" ] || continue
        case "$(fl_side_of "$f")" in B|AB) [ "$ENABLE_ACCOUNT_B" = true ] || continue; hasb=1 ;; esac
        case "$(fl_needs_of "$f")" in
          domain) [ -n "$DOMAIN_NAME" ] || continue ;;
          manual) continue ;;
        esac
        list="$list $n"
      done
      [ "$hasb" = 0 ] || require_account B
      pick=
      # shellcheck disable=SC2086
      set -- $list
      while [ $# -gt 0 ]; do
        i=$((RANDOM % $#)); n=0; cand=; next=
        for c in "$@"; do
          if [ "$n" -eq "$i" ]; then cand=$c; else next="$next $c"; fi
          n=$((n+1))
        done
        # shellcheck disable=SC2086
        set -- $next
        if /bin/bash "$FL_HERE/faults/$cand.sh" check > /dev/null 2>&1; then pick=$cand; break; fi
      done
      [ -n "$pick" ] || die "no change fits days $days with the layers that are applied now. Nothing was changed."
      accts="account $ACCOUNT_A_ID"
      [ "$hasb" = 0 ] || accts="accounts $ACCOUNT_A_ID and $ACCOUNT_B_ID (either may be changed)"
      if [ "$yes" != 1 ]; then
        confirm "Apply one randomly chosen change in $accts, $REGION?" || die "not confirmed; nothing was changed"
      fi
      fl_mkstate; : > "$TRACE"; chmod 600 "$TRACE"
      if FAULT_BLIND=1 /bin/bash "$FL_HERE/faults/$pick.sh" inject -y > "$TRACE" 2>&1; then
        rm -f "$TRACE"
        echo "A change is active. Diagnose it from evidence, not from the console alone. Send steady traffic while you diagnose: run three loops in parallel, each requesting the same URL and then pausing a random 1 to 3 seconds, for about ten minutes. Once during the drill also start one new deployment (./day02/svc.sh redeploy) and send one short burst of load, because some changes show only then. Put it back with ./fault.sh restore; ./fault.sh reveal shows the answer."
      else
        fl_failed >&2
        exit 1
      fi ;;
    restore)
      load_env; fl_paths
      if ! fl_present; then echo "Nothing to restore: no change is recorded."; exit 0; fi
      if ! fl_rec_ok; then die "the record is unreadable or was not made by this tool. $FL_STUCK"; fi
      n=$(jq -r .fault "$REC")
      fl_mkstate; : > "$TRACE"; chmod 600 "$TRACE"
      if /bin/bash "$FL_HERE/faults/$n.sh" restore > "$TRACE" 2>&1; then rc=0; else rc=$?; fi
      # only this tool's own lines are shown: raw API errors would name the service that was changed
      /usr/bin/grep -E '^(OK:|ERROR:|Nothing to restore)' "$TRACE" || true
      if [ "$rc" -eq 0 ]; then rm -f "$TRACE"; else echo "Restore did not finish. Run it again; details are in $TRACE (reading it may reveal the cause). $FL_STUCK" >&2; fi
      exit "$rc" ;;
    forget)
      load_env; fl_paths
      if ! fl_present; then echo "Nothing to forget: no change is recorded."; exit 0; fi
      confirm "Drop the record of the active change? Nothing in AWS is touched, and a change that is still in place stays in place." || die "not dropped"
      if [ -d "$REC" ] && [ ! -L "$REC" ]; then rm -rf "$REC"; else rm -f "$REC"; fi
      ok "record dropped." ;;
    reveal)
      load_env; fl_paths
      if [ -e "$REC" ] && [ ! -L "$REC" ] && fl_rec_ok; then n=$(jq -r .fault "$REC")
      elif [ -e "$LAST" ] && [ ! -L "$LAST" ] && [ "$(wc -c < "$LAST" | tr -d ' ')" -le 3 ]; then n=$(cat "$LAST")
      else die "nothing has been applied yet, so there is nothing to reveal."; fi
      case "$n" in 0[1-9]|1[0-4]) ;; *) die "nothing has been applied yet, so there is nothing to reveal." ;; esac
      confirm "This shows the answer and ends the blind drill. Show it?" || die "not shown"
      echo "Fault $n"
      awk -v h="## Fault $n" 'index($0, "## Fault ") == 1 { p = (index($0, h) == 1 && substr($0, length(h) + 1, 1) !~ /[0-9]/) } p' "$FL_HERE/faults/SOLUTION.md" ;;
    *)
      echo "usage: fault.sh targets | random --days X-Y [-y] | restore | forget | reveal" >&2; exit 2 ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then fl_main "$@"; fi
