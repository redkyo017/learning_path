#!/usr/bin/env bash
# Read-only guard, fail closed (up.sh calls it before BLUE_GREEN -> ROLLING
# or any ALB replacement): the production rule must send exactly blue=100 /
# others=0, the ECS service must exist and be ACTIVE, and no service deployment
# may be pending or running. Any missing, empty or unparsable answer dies.
# Usage: check-live-blue.sh   (bash 3.2)
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../../lib/common.sh
. "$HERE/../../lib/common.sh"
# shellcheck source=../../lib/days.sh
. "$HERE/../../lib/days.sh"

load_env
lab_clean_env   # same Terraform environment as tf.sh and up.sh: default workspace, no ambient TF_*/AWS_*
require_region
require_account A

rule=$(tf_out service prod_rule_arn) || exit 1
blue=$(tf_out service tg_blue_arn) || exit 1
cluster=$(tf_out service cluster_name) || exit 1
svc=$(tf_out service service_name) || exit 1
# The OK path needs ALL FOUR outputs null: that is "there is no service layer". Anything else that is
# null or empty is a half-built or unreadable state and must stop the caller.
# ...and the state FILE must hold no ECS service: a failed destroy wipes the root outputs while the
# resources remain.
if layer_has_type service aws_ecs_service && { [ "$svc" = null ] || [ "$rule" = null ]; }; then
  die "the service state still holds an ECS service but its outputs are missing (a failed apply or destroy?). Refresh them with  ./tf.sh service apply -refresh-only  (or ./tf.sh service plan), or remove the service with ./down.sh; then rerun."
fi
if [ "$rule" = null ] && [ "$blue" = null ] && [ "$cluster" = null ] && [ "$svc" = null ]; then
  ok "this state has no service layer; nothing to check"
  exit 0
fi
# An interrupted FIRST apply leaves outputs but no ECS service: there is nothing to protect and the
# guard must not block the run that would finish the job (blue 100 is needed only for a live service).
if [ "$svc" = null ]; then
  ok "no ECS service has been created yet (service_name is null); nothing to protect. Continue with ./up.sh dayN or ./tf.sh service apply"
  exit 0
fi
for pair in "prod_rule_arn=$rule" "tg_blue_arn=$blue" "cluster_name=$cluster" "service_name=$svc"; do
  v=${pair#*=}
  { [ -n "$v" ] && [ "$v" != null ]; } || die "service output ${pair%%=*} is missing, null or empty while the service exists; the state is inconsistent. Run ./tf.sh service plan to see what is missing, then ./up.sh dayN (or ./tf.sh service apply) to repair it."
done

# Order matters: look at the service and its deployments first, read the rule weights LAST, so the
# weights are the freshest fact when we decide.
desc=$(aws_a ecs describe-services --cluster "$cluster" --services "$svc" --output json) || die "could not describe service $svc"
[ -n "$desc" ] || die "empty answer describing service $svc"
printf '%s' "$desc" | jq -e '(.services | length) == 1 and .services[0].status == "ACTIVE" and ((.failures // []) | length) == 0' >/dev/null \
  || die "service $svc is not exactly one ACTIVE service (missing, draining or failed lookup). Look with  ./tf.sh service plan  and  aws ecs describe-services, repair it, then rerun ./up.sh dayN."

deps=$(aws_a ecs list-service-deployments --cluster "$cluster" --service "$svc" \
  --status PENDING IN_PROGRESS STOP_REQUESTED ROLLBACK_REQUESTED ROLLBACK_IN_PROGRESS --output json) \
  || die "could not list deployments of $svc"
[ -n "$deps" ] || die "empty answer listing deployments of $svc"
n=$(printf '%s' "$deps" | jq -er 'if (.serviceDeployments | type) != "array" then error("no list") elif .nextToken != null then error("more pages") else (.serviceDeployments | length) end') \
  || die "could not read the full deployment list of $svc (unparsable, or a nextToken says there is another page)."
[ "$n" = 0 ] || die "$n deployment(s) pending or running on $svc; wait for them to finish (or stop them), then rerun ./up.sh dayN."

rules=$(aws_a elbv2 describe-rules --rule-arns "$rule" --output json) || die "could not read rule $rule"
[ -n "$rules" ] || die "empty answer for rule $rule"
printf '%s' "$rules" | jq -e --arg b "$blue" '
  (.Rules | length) == 1 and
  ([.Rules[0].Actions[]? | select(.Type == "forward") | .ForwardConfig.TargetGroups[]?] ) as $t |
  ($t | length) >= 1 and
  ([$t[] | select(.TargetGroupArn == $b)] | length) == 1 and
  ([$t[] | select(.TargetGroupArn == $b) | .Weight] | first) == 100 and
  ([$t[] | select(.TargetGroupArn != $b) | .Weight] | all(. == 0))' >/dev/null \
  || die "production rule is not exactly blue=100 / others=0 (or could not be read). Run one more blue/green deployment until blue is live, then retry."
ok "service is ACTIVE, no deployment pending or running, prod rule is blue=100"
