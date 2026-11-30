#!/usr/bin/env bash
# Local arithmetic, no AWS call, no lab.env needed. Cost of each cross-account option for N hours and G gigabytes,
# from the course price table (ap-southeast-1, AWS public price list published 2026-11-18..25, recorded in the spec).
# Sources outside the spec table: peering has "no charge to create" and same-AZ transfer is free
# (https://docs.aws.amazon.com/vpc/latest/peering/what-is-vpc-peering.html); the $0.01/GB for PrivateLink is in the spec table
# (interface endpoint line) and the $0.01/GB for Lattice resources is the "first 1 PB" tier on
# https://aws.amazon.com/vpc/lattice/pricing/ (read 2026-11-30; that page gives no Region column, so treat it as check for ap-southeast-1).
# Every row counts the connection's own components on BOTH sides. PrivateLink rows include the provider's NLB because an
# endpoint service cannot exist without one. The peering and Transit Gateway rows do not: the partner service in B sits behind
# an NLB in this layer whatever the connection is, as do the ALB and tasks, so that cost is the same in every row and left out.
#
#   cost.sh [HOURS] [GB]        defaults: 3 hours, 1 GB. HOURS and GB are whole numbers 1..1000.
#
# A rate the table does not hold is printed as "check" and left out of the sums (the total then says "at least").
set -u
usage() { echo "usage: cost.sh [HOURS] [GB]   (whole numbers 1..1000; defaults 3 and 1)"; }
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -le 2 ] || { usage >&2; exit 2; }
hours=${1-3}; gb=${2-1}
for v in "$hours" "$gb"; do
  case "$v" in
    ''|*[!0-9]*|0*) usage >&2; echo "ERROR: '$v' is not a whole number from 1 to 1000" >&2; exit 2 ;;
  esac
  [ "${#v}" -le 4 ] && [ "$v" -le 1000 ] || { usage >&2; echo "ERROR: '$v' is not a whole number from 1 to 1000" >&2; exit 2; }
done

# name | hourly dollars (or "check") | per-GB dollars (or "check") | what the hourly figure is made of
awk -v H="$hours" -v G="$gb" 'BEGIN {
  # rates from the spec price table
  tgw_att = 0.07; ep_az = 0.013; nlb = 0.0252; task = 0.0123; ip = 0.005; res_ep = 0.026
  lat_svc = 0.0325
  printf "Hours: %d   Gigabytes: %d   (ap-southeast-1, spec price table; account A and B bills added together)\n\n", H, G
  printf "%-26s %9s %7s %9s %9s  %s\n", "option", "per hour", "per GB", "hours", "total", "hourly figure is"
  row("peering", 0, "check", "no charge to create; same-AZ transfer free; cross-AZ per-GB rate: check")
  row("transit gateway", 2 * tgw_att, 0.02, "2 attachments x 0.07 (each owner pays its own)")
  row("tgw + 1:1 NAT (overlap)", 2 * tgw_att, 0.02, "as above PLUS a NAT add-on billed at Regional NAT gateway rates (rate: check)", 1)
  row("privatelink A to B", 2 * ep_az + nlb, 0.01, "endpoint in A, 2 AZ x 0.013, plus the partner NLB in B 0.0252")
  row("privatelink B to A", 2 * ep_az + nlb, 0.01, "endpoint in B, 2 AZ x 0.013, plus NLB in A 0.0252")
  row("privatelink both ways", 4 * ep_az + 2 * nlb, 0.01, "two endpoints x 2 AZ x 0.013, plus an NLB in each account")
  row("lattice resource (A to B)", res_ep + nlb + task + ip, 0.01, "resource endpoint 0.026 + NLB 0.0252 + task 0.0123 + public IP 0.005; gateway rate: check", 1)
  row("lattice service (stretch)", lat_svc, "check", "service 0.0325; a resource in a service network is 0.13 more")
  print ""
  print "Not counted: load balancer capacity units, the always-on partner service, private zones (rate: check), cross-AZ data transfer (check)."
}
function row(name, hr, pergb, note, plus,   hs, gs, ts) {
  hs = (hr == "check") ? "check" : sprintf("%.4f", hr) (plus ? "+" : "")
  gs = (pergb == "check") ? "check" : sprintf("%.2f", pergb)
  if (hr == "check") ts = "check"
  else ts = sprintf("%.4f", hr * H + (pergb == "check" ? 0 : pergb * G)) (pergb == "check" || plus ? "+" : "")
  printf "%-26s %9s %7s %9d %9s  %s\n", name, hs, gs, H, ts, note
}'
