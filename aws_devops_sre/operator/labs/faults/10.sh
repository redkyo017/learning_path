#!/usr/bin/env bash
# DAYS: 5-6
# SIDE: A
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=../fault.sh
. "$HERE/fault.sh"
F_WAIT="Web ACL changes can take about a minute (check)."
f_init() {
  S1=$(tgt t10a "the edge layer with the web ACL on (Day 5: ./up.sh day5)") || exit 1
  S2=$(tgt t10b "the edge layer with the web ACL on (Day 5: ./up.sh day5)") || exit 1
}
f_locate() { jq -nc --arg i "$S1" --arg n "$S2" '{id:$i,name:$n}'; }
f_names() { printf '%s\n' "$(printf '%s' "$1" | jq -r .name)"; }
fl_waf_get() { # HANDLE -> FL_OUT
  fl_call u wafv2 get-web-acl --name "$(printf '%s' "$1" | jq -r .name)" --scope CLOUDFRONT --id "$(printf '%s' "$1" | jq -r .id)" --output json
}
f_read() {
  fl_waf_get "$1" || return $?
  printf '%s' "$FL_OUT" | jq -c '{rules: .WebACL.Rules}'
}
f_extra() {
  fl_waf_get "$1" || return 1
  printf '%s' "$FL_OUT" | jq -c '{lock: .LockToken}'
}
f_put() {
  local in
  fl_waf_get "$1" || return 1
  in=$(printf '%s' "$FL_OUT" | jq -c --argjson want "$2" '.WebACL as $w | ($w | del(.ARN, .Capacity, .ManagedByFirewallManager, .LabelNamespace, .RetrofittedByFirewallManager, .PreProcessFirewallManagerRuleGroups, .PostProcessFirewallManagerRuleGroups) | with_entries(select(.value != null))) + {Scope: "CLOUDFRONT", Rules: $want.rules, LockToken: .LockToken}') || return 1
  aws_use1 wafv2 update-web-acl --cli-input-json "$in" --cli-binary-format base64 --output json > /dev/null
}
# something else changed the rules afterwards: take out only the rule this change added
f_third() { printf '%s' "$1" | jq -ce 'if (.rules | map(.Name) | index("extra-rule")) != null then .rules |= map(select(.Name != "extra-rule")) else error("not ours") end'; }
f_make() {
  printf '%s' "$1" | jq -ce 'if (.rules | map(.Name) | index("extra-rule")) != null then error("present") else . end | (([.rules[].Priority] | max // 0) + 10) as $p | .rules += [{Name: "extra-rule", Priority: $p, Action: {Block: {}}, Statement: {ByteMatchStatement: {SearchString: "L3N0YXR1cw==", FieldToMatch: {UriPath: {}}, TextTransformations: [{Priority: 0, Type: "NONE"}], PositionalConstraint: "STARTS_WITH"}}, VisibilityConfig: {SampledRequestsEnabled: true, CloudWatchMetricsEnabled: true, MetricName: "extra-rule"}}]'
}
fault_main "$@"
