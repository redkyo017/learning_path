#!/usr/bin/env bash
# Hermetic test runner. Discovers tests/*_test.sh; each defines test_* functions.
# No real aws, no network, no writes outside a mktemp dir. Works on bash 3.2.
TESTS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LABS_DIR=$(cd "$TESTS_DIR/.." && pwd)
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/opslab-tests.XXXXXX") || exit 2
trap 'rm -rf "$ROOT"' EXIT
export TESTS_DIR LABS_DIR
RESULTS="$ROOT/results"; : > "$RESULTS"

# ---- helpers available to test files ----
new_sandbox() {  # fresh sandbox with fake tools; sets SB, STUB_LOG, PATH
  SB=$(mktemp -d "$ROOT/sb.XXXXXX"); mkdir -p "$SB/bin" "$SB/home"
  local v
  for v in $(compgen -v | /usr/bin/grep -E '^(LAB_|AWS_|STUB_|TF_|_VERIFIED)|^(LAYERS_DIR|FAULT_TARGETS_FILE)$'); do unset "$v"; done
  export HOME="$SB/home" STUB_LOG="$SB/aws.log" LAB_ENV_FILE="$SB/lab.env"
  # never read the learner's own states: the scripts also look at labs/layers and capstone/work
  export LAB_REF_LAYERS_DIR="$SB/no-ref-layers"
  : > "$STUB_LOG"; : > "$STUB_LOG.sv"; : > "$STUB_LOG.env"
  cp "$TESTS_DIR/stub/aws" "$SB/bin/aws"; chmod +x "$SB/bin/aws"
  local _s
  for _s in terraform docker curl; do cp "$TESTS_DIR/stub/$_s" "$SB/bin/$_s"; done
  if [ -x /usr/bin/jq ]; then ln -s /usr/bin/jq "$SB/bin/jq"; else printf '#!/bin/bash\nexit 0\n' > "$SB/bin/jq"; fi
  for _tool in dig openssl; do printf '#!/bin/bash\nexit 0\n' > "$SB/bin/$_tool"; done
  printf '#!/bin/bash\n[ "${1:-}" = -m ] && { echo arm64; exit 0; }\nexec /usr/bin/uname "$@"\n' > "$SB/bin/uname"
  chmod +x "$SB"/bin/*
  export PATH="$SB/bin:/usr/bin:/bin"
}
write_env() {  # write_env [KEY=VALUE overrides...]
  { echo "ACCOUNT_A_ID=444444444444"; echo "ACCOUNT_B_ID=555555555555"
    echo "PROFILE_A=lab-a"; echo "PROFILE_B=lab-b"; echo "REGION=ap-southeast-1"
    echo "NAME_PREFIX=opslab"; echo "MY_IP_CIDR=203.0.113.7/32"; echo "DOMAIN_NAME=lab.example.net"
    echo "ENABLE_ACCOUNT_B=true"; echo "STATE_DIR=$SB/state"
  } > "$LAB_ENV_FILE"
  local kv k
  for kv in "$@"; do k=${kv%%=*}
    /usr/bin/grep -v "^$k=" "$LAB_ENV_FILE" > "$LAB_ENV_FILE.t"; mv "$LAB_ENV_FILE.t" "$LAB_ENV_FILE"
    echo "$kv" >> "$LAB_ENV_FILE"
  done
}
fail() { echo "  assert failed: $*" >&2; return 1; }
assert_status() { [ "$1" -eq "$2" ] || fail "exit status $1, wanted $2 ${3:-}"; }
assert_eq() { [ "$1" = "$2" ] || fail "got '$1', wanted '$2'"; }
assert_nonzero() { [ "$1" -ne 0 ] || fail "exit status 0, wanted non-zero ${2:-}"; }
assert_contains() { printf '%s' "$1" | /usr/bin/grep -qF -- "$2" || fail "output lacks '$2'. Got: $1"; }
assert_not_contains() { printf '%s' "$1" | /usr/bin/grep -qF -- "$2" && fail "output has '$2'. Got: $1"; return 0; }
# Fail closed: a logged "service verb" is a read only if it is describe*/list*/head*, `s3 ls`,
# sts get-caller-identity, --version, or on this short get- allowlist. Everything else, including
# credential-issuing reads (sts get-session-token, ecr get-login-password/get-authorization-token,
# secretsmanager get-secret-value, ssm get-parameter, logs start-query), counts as mutating.
is_mutating_call() {  # is_mutating_call "service verb"
  case "$1" in
    --version|'sts get-caller-identity'|'s3 ls') return 1 ;;
    *' get-metric-data'|*' get-metric-statistics'|*' get-distribution'|*' get-distribution-config'|*' get-web-acl'|*' get-role'|*' get-policy'|*' get-policy-version'|'logs get-log-events'|'wafv2 get-logging-configuration'|'cloudfront get-vpc-origin') return 1 ;;
    *' get-'*|*' start-'*) return 0 ;;
  esac
  case "$1" in
    [a-z0-9]*' describe-'*|[a-z0-9]*' list-'*|[a-z0-9]*' head-'*) return 1 ;;
  esac
  return 0
}
assert_no_mutating() {  # anchored on the stub's parsed "service verb" field, never on argument text
  local l bad=
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    if is_mutating_call "$l"; then bad="$bad[$l]"; fi
  done < "$STUB_LOG.sv"
  [ -z "$bad" ] || fail "mutating call logged: $bad"
}

# ---- discovery and execution ----
total=0; failed=0
for f in "$TESTS_DIR"/*_test.sh; do
  [ -e "$f" ] || continue
  for tname in $(/usr/bin/grep -o '^test_[A-Za-z0-9_]*' "$f"); do
    # TEST_FILTER=regex runs only matching tests (fast mutation checks); unset = everything
    if [ -n "${TEST_FILTER:-}" ] && ! printf '%s' "$tname" | /usr/bin/grep -Eq "$TEST_FILTER"; then continue; fi
    total=$((total+1))
    out=$( ( set +e; source "$f"; new_sandbox; set -e; "$tname" ) 2>&1 ); rc=$?
    if [ $rc -eq 0 ]; then echo "PASS $(basename "$f"):$tname"
    else failed=$((failed+1)); echo "FAIL $(basename "$f"):$tname"; printf '%s\n' "$out" | sed 's/^/    /'; fi
  done
done
echo "---- $((total-failed))/$total passed"
[ "$total" -gt 0 ] && [ "$failed" -eq 0 ]
