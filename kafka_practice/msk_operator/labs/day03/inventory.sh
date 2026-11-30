#!/usr/bin/env bash
set -eu
set -o pipefail
export AWS_PAGER=""
usage() {
  echo "usage: inventory.sh --fixtures DIR --out DIR" >&2
  echo "       inventory.sh --profile P --region R --expect-account LAST4 --out DIR" >&2
  exit 2
}
FIX=""; PROFILE=""; REGION=""; EXPECT=""; OUT=""
ALLOW='["connector.class","tasks.max","topics","topics.regex","errors.tolerance","errors.deadletterqueue.topic.name","errors.deadletterqueue.context.headers.enable","errors.log.enable","config.action.reload","key.converter","value.converter"]'
SAFE='def safe: if type=="string" and test("^[=+@\\-\\t\\r]") then ([39]|implode)+. else . end;'

arn_name() { local a="${1%/*}"; echo "${a##*/}"; }

aws_ro() {
  case "$1 $2" in
    "sts get-caller-identity"|"kafka list-clusters-v2"|"kafkaconnect list-connectors"|"kafkaconnect describe-connector"|"kafkaconnect list-custom-plugins"|"kafkaconnect list-worker-configurations"|"kafkaconnect describe-worker-configuration") ;;
    *) echo "blocked aws call: $1 $2" >&2; exit 3 ;;
  esac
  if [ -n "$FIX" ]; then
    local f
    case "$1 $2" in
      "sts get-caller-identity") f=sts.json ;;
      "kafka list-clusters-v2") f=clusters.json ;;
      "kafkaconnect list-connectors") f=connectors.json ;;
      "kafkaconnect list-custom-plugins") f=plugins.json ;;
      "kafkaconnect list-worker-configurations") f=worker-configs.json ;;
      "kafkaconnect describe-connector") f="describe-connector-$(arn_name "${4:-}").json" ;;
      *) f="describe-worker-config-$(arn_name "${4:-}").json" ;;
    esac
    if [ -f "$FIX/$f" ]; then cat "$FIX/$f"; else echo "fixture missing: $f" >&2; return 254; fi
  else
    aws --profile "$PROFILE" --region "$REGION" --output json "$@" </dev/null
  fi
}

if [ -n "${INVENTORY_LIB:-}" ]; then return 0; fi

while [ $# -gt 0 ]; do
  case "$1" in
    --fixtures) [ $# -ge 2 ] || usage; FIX="$2"; shift 2 ;;
    --profile) [ $# -ge 2 ] || usage; PROFILE="$2"; shift 2 ;;
    --region) [ $# -ge 2 ] || usage; REGION="$2"; shift 2 ;;
    --expect-account) [ $# -ge 2 ] || usage; EXPECT="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || usage; OUT="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$OUT" ] || usage
if [ -n "$FIX" ]; then
  [ -z "$PROFILE$REGION$EXPECT" ] || usage
  [ -d "$FIX" ] || { echo "no such fixtures dir" >&2; exit 2; }
else
  [ -n "$PROFILE" ] && [ -n "$REGION" ] && [ -n "$EXPECT" ] || usage
  case "$EXPECT" in [0-9][0-9][0-9][0-9]) ;; *) echo "--expect-account takes exactly 4 digits" >&2; exit 2 ;; esac
  command -v aws >/dev/null || { echo "aws not found" >&2; exit 2; }
fi
command -v jq >/dev/null || { echo "jq not found" >&2; exit 2; }

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$OUT"

if ! aws_ro sts get-caller-identity > "$W/sts.json" 2>/dev/null; then
  [ -n "$FIX" ] || { echo "cannot read the caller identity: check the profile and your login. Stopping." >&2; exit 4; }
  echo '{}' > "$W/sts.json"
fi
acct=$(jq -r '.Account // "000000000000"' "$W/sts.json")
last4="${acct: -4}"
if [ -z "$FIX" ] && [ "$last4" != "$EXPECT" ]; then
  echo "account mismatch: expected ****$EXPECT, running as ****$last4. Stopping." >&2
  exit 4
fi
echo "account: ****$last4  mode: $([ -n "$FIX" ] && echo fixtures || echo "live read-only")"

aws_ro kafka list-clusters-v2 > "$W/clusters.json"
jq -r "$SAFE"'(["cluster","type","broker_instance_type","kafka_version","state","metadata_mode"]|@csv),
  (.ClusterInfoList[]? | [.ClusterName, .ClusterType, (.Provisioned.BrokerNodeGroupInfo.InstanceType // ""),
   (.Provisioned.CurrentBrokerSoftwareInfo.KafkaVersion // ""), .State,
   (if ((.Provisioned.CurrentBrokerSoftwareInfo.KafkaVersion // "") | test("kraft")) then "kraft" else "ask" end)] | map(safe) | @csv)' \
  "$W/clusters.json" > "$OUT/clusters.csv"

aws_ro kafkaconnect list-custom-plugins > "$W/plugins.json"
aws_ro kafkaconnect list-worker-configurations > "$W/wclist.json"
aws_ro kafkaconnect list-connectors > "$W/list.json"
jq -r '.connectors[]? | .connectorArn' "$W/list.json" > "$W/arns.txt"
: > "$W/sums.jsonl"; : > "$W/wcs.jsonl"; : > "$W/wcarns.txt"

SUMMARY='. as $d | ($d.connectorConfiguration // {}) as $c
 | ($c | with_entries(select(.key as $k | ($allow | index($k)) != null))) as $cfg
 | ($d.logDelivery.workerLogDelivery // {}) as $l
 | {name: $d.connectorName, state: $d.connectorState, version: $d.kafkaConnectVersion,
    kind: (if ($cfg.topics // $cfg["topics.regex"]) then "sink" else "source" end),
    cfg: $cfg, ref: ([$c[] | tostring | contains("${")] | any),
    autoscaled: (($d.capacity.autoScaling // null) != null),
    auth: ($d.kafkaClusterClientAuthentication.authenticationType // "unknown"),
    enc: ($d.kafkaClusterEncryptionInTransit.encryptionType // "unknown"),
    logs: (($l.cloudWatchLogs.enabled // false) or ($l.firehose.enabled // false) or ($l.s3.enabled // false)),
    role: (($d.serviceExecutionRoleArn // "") | sub("^.*:role/";"")),
    wcarn: ($d.workerConfiguration.workerConfigurationArn // ""),
    plugins: [($d.plugins // [])[] | .customPlugin.customPluginArn | split("/")[1]]}'

n=0
while IFS= read -r arn; do
  [ -n "$arn" ] || continue
  n=$((n+1))
  if aws_ro kafkaconnect describe-connector --connector-arn "$arn" > "$W/raw-$n.json" 2>/dev/null && jq -e '.connectorName' "$W/raw-$n.json" >/dev/null 2>&1; then
    jq -c --argjson allow "$ALLOW" "$SUMMARY" "$W/raw-$n.json" >> "$W/sums.jsonl"
    jq -r '.workerConfiguration.workerConfigurationArn // empty' "$W/raw-$n.json" >> "$W/wcarns.txt"
  else
    nm=$(arn_name "$arn")
    jq -nc --arg n "$nm" '{name:$n, state:"DESCRIBE_FAILED", failed:true}' >> "$W/sums.jsonl"
  fi
  rm -f "$W/raw-$n.json"
done < "$W/arns.txt"

sort -u "$W/wcarns.txt" > "$W/wcu.txt"
m=0
while IFS= read -r warn; do
  [ -n "$warn" ] || continue
  m=$((m+1))
  if aws_ro kafkaconnect describe-worker-configuration --worker-configuration-arn "$warn" > "$W/rawwc-$m.json" 2>/dev/null; then
    jq -c '{arn: .workerConfigurationArn, name: .name,
      keys: [ (try ((.latestRevision.propertiesFileContent // "") | @base64d) catch "") | split("\n")[]
              | select(test("^[ \\t]*[^#! \\t=][^=]*=")) | split("=")[0] | gsub("[ \\t]";"") ]}
      | . + {has_offset: (.keys | index("offset.storage.topic") != null)}' "$W/rawwc-$m.json" >> "$W/wcs.jsonl" || true
  fi
  rm -f "$W/rawwc-$m.json"
done < "$W/wcu.txt"

jq -s '.' "$W/sums.jsonl" > "$W/sums.json"
jq -s '.' "$W/wcs.jsonl" > "$W/wcs.json"

jq -r --slurpfile wcs "$W/wcs.json" "$SAFE"'
 def wcof: . as $s | (($wcs[0] | map(select(.arn == $s.wcarn))) | .[0]);
 (["connector","state","connect_version","kind","connector_class","tasks_max","capacity","auth","encryption","logs","role","worker_config","plugins","topics","errors_tolerance","dlq_topic","worker_config_keys"] | @csv),
 (.[] | if .failed then [.name,"DESCRIBE_FAILED"] else
   (wcof) as $w
   | [.name,.state,.version,.kind,.cfg["connector.class"],.cfg["tasks.max"],(if .autoscaled then "autoscaled" else "provisioned" end),
      .auth,.enc,(if .logs then "on" else "off" end),.role,
      (if $w then $w.name elif .wcarn == "" then "default" else "unknown" end),(.plugins | join(";")),
      (.cfg.topics // .cfg["topics.regex"]),.cfg["errors.tolerance"],.cfg["errors.deadletterqueue.topic.name"],
      (if $w then ($w.keys | join(";")) else "" end)] end | map(safe) | @csv)' "$W/sums.json" > "$OUT/connectors.csv"

jq -r --slurpfile wcs "$W/wcs.json" "$SAFE"'
 def wcof: . as $s | (($wcs[0] | map(select(.arn == $s.wcarn))) | .[0]);
 . as $all | ($all | map(select((.failed // false) | not))) as $ok
 | def row($r;$s;$y;$f): [.name,$r,$s,$y,$f];
 (["connector","rule","severity","why","fact"] | @csv),
 ( ([$all[] | select(.failed) | [.name,"DESCRIBE_FAILED","medium","describe-connector failed: treat as unknown, ask the owner","D1"]]
  + [$ok[] | . as $c | wcof as $w | (
     (select(.version == "2.7.1") | row("K271";"high";"Connect 2.7.1: restart skips tasks, version cannot change by update, effect of the KRaft move not confirmed";"R1;M2;Z6;Z9")),
     (select(.logs | not) | row("NO_LOGS";"medium";"no log destination enabled: task errors will not be readable";"M12")),
     (select(.kind == "sink" and .cfg["errors.tolerance"] == "all" and ((.cfg["errors.deadletterqueue.topic.name"] // "") == "")) | row("TOLERANCE_NO_DLQ";"high";"sink skips bad records with no dead letter queue: silent loss";"K5;K6")),
     (select(.autoscaled and (.cfg["tasks.max"] != null)) | row("AUTOSCALED";"low";"autoscaled capacity: tasks.max is ignored";"M14")),
     (select(.role != "" and ([$ok[] | select(.role == $c.role)] | length) > 1) | row("SHARED_ROLE";"medium";("role " + .role + " is used by more than one connector");"M13")),
     (select(.kind == "source" and (.wcarn == "" or $w == null or ($w.has_offset | not))) | row("NO_OFFSET_TOPIC";"high";"default, unreadable or no offset.storage.topic: source offsets sit in an MSK-named topic that a replacement connector will not find";"M7;M8")),
     (select(.enc == "PLAINTEXT" or .auth == "NONE") | row("PLAINTEXT_OR_NOAUTH";"high";"no encryption in transit or no client authentication";"D1")),
     (select(.state != "RUNNING") | row("STATE_NOT_RUNNING";(if .state == "FAILED" then "high" else "medium" end);("state is " + .state);"D1")),
     (select(.ref and ((.cfg["config.action.reload"] // "") != "none")) | row("RELOAD_DEFAULT";"low";"config provider reference without config.action.reload=none: restarts on its own";"M15"))
   )]) | .[] | map(safe) | @csv)' "$W/sums.json" > "$OUT/risks.csv"

nc=$(( $(wc -l < "$OUT/connectors.csv") - 1 ))
nr=$(( $(wc -l < "$OUT/risks.csv") - 1 ))
echo "clusters: $(( $(wc -l < "$OUT/clusters.csv") - 1 ))  connectors: $nc  risk rows: $nr  custom plugins: $(jq '.customPlugins | length' "$W/plugins.json")  worker configurations: $(jq '.workerConfigurations | length' "$W/wclist.json")"
echo "written: $OUT/clusters.csv $OUT/connectors.csv $OUT/risks.csv"
