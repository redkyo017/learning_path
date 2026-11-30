#!/usr/bin/env bash
# One-off cross-account check: ask the app that runs in account A (or the partner app in account B) to
# call NAME and show what came back.
#
#   probe.sh a|b NAME        NAME: partner | team | overlap
#
# How it works (no ECS Exec, nothing opened to the internet): the app answers GET /call/NAME by calling
# the fixed private name NAME.<prefix>.internal from inside its own VPC. This script finds one running
# task of the service (a: service layer app; b: the partner service in B) with read-only ECS/EC2 calls,
# reads its public IP and runs `curl http://IP:8080/call/NAME` from your machine.
# Needs: the service layer applied WITH enable_probe=true (it opens task port 8080 to your MY_IP_CIDR
# only, in A and in B; turn it off again afterwards), and the xacct toggle for the path you test.
# Direction a = traffic from A's app towards NAME; b = from B's partner app towards NAME.
# The app listens on 8080 unless you changed app_port_override (then this probe is wrong for a).
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=lib/days.sh
. "$HERE/lib/days.sh"

usage() {
  cat <<'EOT'
usage: probe.sh a|b NAME      (NAME: partner | team | overlap)
a = the app in account A calls NAME; b = the partner app in account B calls NAME.
Needs the service layer applied with enable_probe=true (tf.sh service apply -var enable_probe=true ...).
Read-only AWS calls only; the HTTP request goes from your machine to the task's public IP on 8080.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -eq 2 ] || { usage >&2; exit 2; }
side=$1; name=$2
case "$side" in a|b) ;; *) usage >&2; die "first argument must be a or b" ;; esac
case "$name" in partner|team|overlap) ;; *) usage >&2; die "NAME must be partner, team or overlap (the app refuses anything else)" ;; esac

load_env
lab_clean_env
[ "$side" != b ] || [ "$ENABLE_ACCOUNT_B" = true ] || die "probe.sh b needs ENABLE_ACCOUNT_B=true in lab.env."
require_region
require_account A
[ "$ENABLE_ACCOUNT_B" != true ] || require_account B
command -v curl >/dev/null 2>&1 || die "curl not found"

if [ "$side" = a ]; then ckey=cluster_name; skey=service_name; else ckey=partner_cluster; skey=partner_service; fi
cluster=$(tf_out service "$ckey") || exit 1
service=$(tf_out service "$skey") || exit 1
{ [ "$cluster" != null ] && [ "$service" != null ]; } || die "the service layer has no $ckey/$skey (not applied, or account B is off). Run ./up.sh first."

if [ "$side" = a ]; then
  tasks=$(aws_a ecs list-tasks --cluster "$cluster" --service-name "$service" --desired-status RUNNING --output json) || exit 1
else
  tasks=$(aws_b ecs list-tasks --cluster "$cluster" --service-name "$service" --desired-status RUNNING --output json) || exit 1
fi
task=$(printf '%s' "$tasks" | jq -er '.taskArns[0]') || die "no running task in $cluster/$service."

if [ "$side" = a ]; then
  desc=$(aws_a ecs describe-tasks --cluster "$cluster" --tasks "$task" --output json) || exit 1
else
  desc=$(aws_b ecs describe-tasks --cluster "$cluster" --tasks "$task" --output json) || exit 1
fi
eni=$(printf '%s' "$desc" | jq -er '[.tasks[0].attachments[]? | select(.type == "ElasticNetworkInterface") | .details[] | select(.name == "networkInterfaceId") | .value][0]') \
  || die "could not find the network interface of task $task."
if [ "$side" = a ]; then
  nics=$(aws_a ec2 describe-network-interfaces --network-interface-ids "$eni" --output json) || exit 1
else
  nics=$(aws_b ec2 describe-network-interfaces --network-interface-ids "$eni" --output json) || exit 1
fi
ip=$(printf '%s' "$nics" | jq -er '.NetworkInterfaces[0].Association.PublicIp') || die "task $task has no public IP."
case "$ip" in *[!0-9.]*|'') die "unexpected public IP '$ip'." ;; esac

echo "Asking the $([ "$side" = a ] && echo app in account A || echo partner app in account B) to call '$name' (task $ip:8080)"
curl -sS --fail-with-body --noproxy '*' --max-time 10 "http://$ip:8080/call/$name" \
  || die "no usable answer from http://$ip:8080/call/$name. If it timed out, apply the service layer with -var enable_probe=true and check MY_IP_CIDR. If it returned 4xx/5xx, the body printed above is the app's own answer about '$name': the path is not working."
