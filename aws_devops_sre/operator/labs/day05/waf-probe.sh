#!/usr/bin/env bash
# Day 5 helper for the CLOUDFRONT-scope web ACL. AWS calls are describe/get/list only; `send` also makes
# ordinary HTTP requests to YOUR distribution (that is traffic, not a change).
#
#   waf-probe.sh status          web ACL rules and overrides, is it attached to the distribution, where logs go
#   waf-probe.sh logs [N]        the newest N WAF log records (default 15), one line each
#   waf-probe.sh logs raw        the newest record, whole, as formatted JSON (to read the real field and label names)
#   waf-probe.sh names           compare the rule names in layers/edge/waf.tf with the names AWS lists now
#   waf-probe.sh send CASE       ok | xss | log4j | nouseragent | body PATH [KB] | flood [N] (N up to 400, default 400)
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: waf-probe.sh status | logs [N|raw] | names | send ok|xss|log4j|nouseragent | send body PATH [KB] | send flood [N]
Run from aws_devops_sre/operator/labs. Needs ./up.sh day5 (the web ACL exists) except for `names`.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -ge 1 ] || { usage >&2; exit 2; }
cmd=$1; shift
case "$cmd" in
  status|names) [ $# -eq 0 ] || { usage >&2; exit 2; } ;;
  logs) [ $# -le 1 ] || { usage >&2; exit 2; } ;;
  send) [ $# -ge 1 ] || { usage >&2; exit 2; } ;;
  *) usage >&2; exit 2 ;;
esac

load_env
lab_clean_env
require_region
require_account A

edge_out() { # edge_out NAME -> value; dies when the output is null (WAF off or layer not applied)
  local v
  v=$(tf_out edge "$1") || exit 1
  [ "$v" != null ] || die "edge output '$1' is null: run ./up.sh day5 first (the web ACL exists only with enable_waf=true)."
  printf '%s' "$v"
}

case "$cmd" in
  status)
    command -v jq >/dev/null 2>&1 || die "jq not found on PATH"
    id=$(edge_out web_acl_id) || exit 1
    name=$(edge_out web_acl_name) || exit 1
    arn=$(edge_out web_acl_arn) || exit 1
    dist=$(edge_out distribution_id) || exit 1
    js=$(aws_use1 wafv2 get-web-acl --scope CLOUDFRONT --name "$name" --id "$id" --output json) || die "COULD NOT READ the web ACL"
    printf '%s' "$js" | jq -r '.WebACL | "web ACL \(.Name): capacity \(.Capacity), default action \(.DefaultAction | keys | join(","))",
      (.Rules | sort_by(.Priority)[] | "  \(.Priority)  \(.Name)  action=\(.Action // {} | keys | join(","))  group_override=\(.OverrideAction // {} | keys | join(","))  per-rule count overrides=\((.Statement.ManagedRuleGroupStatement.RuleActionOverrides // []) | length)")' \
      || die "could not parse the web ACL answer"
    attached=$(aws_a cloudfront get-distribution --id "$dist" --query 'Distribution.DistributionConfig.WebACLId' --output text) || die "COULD NOT READ the distribution"
    if [ "$attached" = "$arn" ]; then echo "attached: the distribution $dist uses this web ACL"
    elif [ -z "$attached" ] || [ "$attached" = None ]; then echo "NOT ATTACHED: the distribution has no web ACL, so nothing is filtered"; fail=1
    else echo "the distribution's WebACLId is '$attached', which is not the ARN above: check before you trust it"; fail=1; fi
    dest=$(aws_use1 wafv2 get-logging-configuration --resource-arn "$arn" --query 'LoggingConfiguration.LogDestinationConfigs' --output text) || die "COULD NOT READ the logging configuration (is logging on?)"
    echo "log destination: $dest"
    [ "${fail:-0}" = 0 ] || exit 1
    ;;
  logs)
    command -v jq >/dev/null 2>&1 || die "jq not found on PATH"
    arg=${1:-15}
    raw=0; n=15
    if [ "$arg" = raw ]; then raw=1; n=1; else
      case "$arg" in ''|*[!0-9]*) die "N must be a number from 1 to 100, or the word raw" ;; esac
      [ "$arg" -ge 1 ] && [ "$arg" -le 100 ] || die "N must be from 1 to 100"
      n=$arg
    fi
    group=aws-waf-logs-${NAME_PREFIX}-edge
    streams=$(aws_use1 logs describe-log-streams --log-group-name "$group" --order-by LastEventTime --descending --query 'logStreams[:3].logStreamName' --output text) \
      || die "COULD NOT READ log group $group in us-east-1 (is the web ACL on? ./up.sh day5)"
    streams=$(printf '%s\n' "$streams" | tr '\t' '\n' | sed '/^$/d;/^None$/d')
    if [ -z "$streams" ]; then echo "no log stream yet in $group: send a request, wait a few minutes, try again (the delay is not documented: check, and write down what you measure)"; exit 1; fi
    all=
    for s in $streams; do
      ev=$(aws_use1 logs get-log-events --log-group-name "$group" --log-stream-name "$s" --limit "$n" --no-start-from-head --output json --query 'events[]') \
        || die "COULD NOT READ stream $s"
      all="$all
$ev"
    done
    if [ "$raw" = 1 ]; then
      printf '%s' "$all" | jq -s 'add // [] | sort_by(.timestamp) | last | (.message | fromjson? // .)' || die "could not parse the log events"
      exit 0
    fi
    printf '%s' "$all" | jq -r -s --argjson n "$n" 'add // [] | sort_by(.timestamp) | .[-$n:][] | (.message | fromjson? // {}) as $m
      | "\((.timestamp / 1000) | floor | todate)  \($m.action // "?")  \($m.httpRequest.clientIp // "?")  \($m.httpRequest.httpMethod // "?") \($m.httpRequest.uri // "?")  terminating=\($m.terminatingRuleId // "-")  group-rule=\([$m.ruleGroupList[]? | .terminatingRule.ruleId? // empty] | join(","))  counted=\(([$m.nonTerminatingMatchingRules[]? | .ruleId] + [$m.ruleGroupList[]? | .nonTerminatingMatchingRules[]? | .ruleId]) | join(","))  labels=\([$m.labels[]? | (.name? // .)] | join(","))"' \
      || die "could not parse the log events"
    ;;
  names)
    command -v jq >/dev/null 2>&1 || die "jq not found on PATH"
    wafmain=$LAYERS_DIR/edge/waf.tf
    [ -f "$wafmain" ] || die "$wafmain not found"
    bad=0
    for pair in "AWSManagedRulesCommonRuleSet:crs_rules" "AWSManagedRulesKnownBadInputsRuleSet:kbi_rules"; do
      group=${pair%%:*}; var=${pair##*:}
      mine=$(awk -v v="$var" '$0 ~ "^[[:space:]]*" v "[[:space:]]*=[[:space:]]*\\[" {on=1; next} on && /\]/ {exit} on {print}' "$wafmain" | /usr/bin/grep -o '"[A-Za-z0-9_]*"' | tr -d '"' | sort -u)
      [ -n "$mine" ] || die "found no rule names for $var in $wafmain"
      theirs=$(aws_use1 wafv2 describe-managed-rule-group --scope CLOUDFRONT --vendor-name AWS --name "$group" --query 'Rules[].Name' --output text) || die "COULD NOT READ rule group $group"
      theirs=$(printf '%s\n' "$theirs" | tr '\t' '\n' | sed '/^$/d;/^None$/d' | sort -u)
      [ -n "$theirs" ] || die "AWS returned no rule names for $group: cannot compare"
      echo "== $group: $(printf '%s\n' "$mine" | wc -l | tr -d ' ') names in waf.tf, $(printf '%s\n' "$theirs" | wc -l | tr -d ' ') listed by AWS"
      only_mine=$(comm -23 <(printf '%s\n' "$mine") <(printf '%s\n' "$theirs"))
      only_theirs=$(comm -13 <(printf '%s\n' "$mine") <(printf '%s\n' "$theirs"))
      if [ -n "$only_mine" ]; then echo "  IN waf.tf BUT NOT IN AWS (AWS WAF silently ignores an override with an unknown name; that rule keeps its own action):"; printf '%s\n' "$only_mine" | sed 's/^/    /'; bad=1; fi
      if [ -n "$only_theirs" ]; then echo "  IN AWS BUT NOT IN waf.tf (not overridden: it enforces even in count mode):"; printf '%s\n' "$only_theirs" | sed 's/^/    /'; bad=1; fi
      [ -n "$only_mine$only_theirs" ] || echo "  identical"
    done
    [ "$bad" = 0 ] || exit 1
    ;;
  send)
    command -v curl >/dev/null 2>&1 || die "curl not found"
    dom=$(edge_out distribution_domain) || exit 1
    base=https://$dom
    case_=$1; shift
    one() { # one CURL-ARGS... URL : prints the HTTP status code only (the body goes to /dev/null)
      curl -s -o /dev/null --max-time 20 -w '%{http_code}' "$@"
    }
    hint() { echo "  403 = refused at CloudFront (WAF block); 405 or 200 = the request reached the app (the app answers GET only)"; }
    case "$case_" in
      ok|xss|log4j|nouseragent)
        [ $# -eq 0 ] || die "send $case_ takes no argument"
        case "$case_" in
          ok) label="GET /healthz"; code=$(one "$base/healthz") || die "curl failed (exit $?)" ;;
          xss) label="GET /echo?q=<script>alert(1)</script>"; code=$(one "$base/echo?q=%3Cscript%3Ealert(1)%3C%2Fscript%3E") || die "curl failed (exit $?)" ;;
          log4j) label='GET /echo?x=${jndi:ldap://example.invalid/a} (URL-encoded)'; code=$(one "$base/echo?x=%24%7Bjndi%3Aldap%3A%2F%2Fexample.invalid%2Fa%7D") || die "curl failed (exit $?)" ;;
          nouseragent) label="GET /healthz without a User-Agent header"; code=$(one -H 'User-Agent:' "$base/healthz") || die "curl failed (exit $?)" ;;
        esac
        echo "$label -> $code"
        [ "$case_" = ok ] || hint ;;
      body)
        [ $# -ge 1 ] && [ $# -le 2 ] || die "usage: send body PATH [KB]"
        path=$1; kb=${2:-12}
        case "$path" in /*) ;; *) die "PATH must start with /" ;; esac
        case "$path" in *[!A-Za-z0-9/._-]*) die "PATH may hold only letters, digits and / . _ -" ;; esac
        case "$kb" in ''|*[!0-9]*) die "KB must be a number from 1 to 15" ;; esac
        [ "$kb" -ge 1 ] && [ "$kb" -le 15 ] || die "KB must be from 1 to 15 (the CloudFront inspection limit is 16 KB; staying below it keeps the test about size, not about oversize handling)"
        code=$(head -c $((kb * 1024)) /dev/zero | tr '\0' 'a' | one --data-binary @- "$base$path") || die "curl failed (exit $?)"
        echo "POST $path with a ${kb} KB body -> $code"; hint ;;
      flood)
        [ $# -le 1 ] || die "usage: send flood [N]"
        n=${1:-400}
        case "$n" in ''|*[!0-9]*) die "N must be a number from 1 to 400" ;; esac
        [ "$n" -ge 1 ] && [ "$n" -le 400 ] || die "N must be from 1 to 400"
        codes=; i=0
        while [ "$i" -lt "$n" ]; do
          c=$(one "$base/healthz") || die "curl failed after $i requests (exit $?)"
          codes="$codes$c
"
          i=$((i+1))
        done
        echo "sent $n GET /healthz; status codes:"
        printf '%s' "$codes" | sort | uniq -c | sed 's/^/  /'
        echo "  the limit counts per source IP over 60 s; AWS says detection is usually under 30 s and can take several minutes: if you see no 403, run it again within a minute" ;;
      *) die "unknown case '$case_' (ok, xss, log4j, nouseragent, body, flood)" ;;
    esac
    ;;
esac
