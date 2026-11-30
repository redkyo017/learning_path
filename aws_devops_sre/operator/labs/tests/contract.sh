#!/usr/bin/env bash
# Usage: contract.sh LAYER
# Statically checks that labs/layers/LAYER/*.tf declare every output name of the
# shared output contract exactly once. Extra outputs are allowed (base has role
# outputs for service). Works on bash 3.2; reads only .tf files directly in the
# layer directory (not modules/ or tests/). Exit 0 = ok, 1 = contract broken, 2 = usage.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LAYERS_DIR=${LAYERS_DIR:-$HERE/../layers}

layer=${1:-}
case "$layer" in
  base)    want="vpc_a_id vpc_a_cidr public_subnet_ids private_subnet_ids rt_public_a_id rt_private_a_ids ecr_repo_url vpc_b_id vpc_b_cidr subnets_b rt_b_id vpc_overlap_id subnets_overlap diag_role_arn_a diag_role_arn_b" ;;
  service) want="alb_arn alb_dns_name alb_sg_id listener_arn prod_rule_arn test_rule_arn tg_blue_arn tg_green_arn cluster_name service_name task_family task_sg_id app_log_group alb_logs_bucket scalable_resource_id partner_cluster partner_service partner_sg_id" ;;
  edge)    want="distribution_id distribution_domain web_acl_arn web_acl_name web_acl_id vpc_origin_id cert_arn_use1 cert_arn_regional" ;;
  xacct)   want="connection_type connection_id a_to_b_url b_to_a_url" ;;
  *) echo "usage: contract.sh base|service|edge|xacct" >&2; exit 2 ;;
esac

dir=$LAYERS_DIR/$layer
[ -d "$dir" ] || { echo "contract: no such layer directory: $dir" >&2; exit 1; }

# One output name per line. Tolerates `output "x" {` and `output "x" { value = ... }`.
declared=$(
  for f in "$dir"/*.tf; do
    [ -f "$f" ] || continue
    sed -n 's/^[[:space:]]*output[[:space:]]*"\([A-Za-z0-9_-]*\)".*/\1/p' "$f"
  done
)
[ -n "$declared" ] || { echo "contract: FAIL $layer declares no outputs" >&2; exit 1; }

rc=0
for name in $want; do
  n=$(printf '%s\n' "$declared" | /usr/bin/grep -c -x -- "$name")
  if [ "$n" -eq 0 ]; then
    echo "contract: FAIL $layer is missing output $name" >&2; rc=1
  elif [ "$n" -gt 1 ]; then
    echo "contract: FAIL $layer declares output $name $n times" >&2; rc=1
  fi
done
[ "$rc" -eq 0 ] && echo "contract: ok $layer ($(printf '%s\n' $want | wc -l | tr -d ' ') outputs)"
exit "$rc"
