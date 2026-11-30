# Day 7 solutions

Read after you tried. The injected fault's explanation is shown only by `./fault.sh reveal`; this file says nothing about it.
Everything here is expected behaviour read from AWS pages and from the layer's code; the author has not run it against AWS. Where it says "check", the first live run decides.

## Predictions

1. `pending-acceptance`. An unaccepted request expires after 7 days (state `expired`, visible to both owners for 2 days)
   ([lifecycle](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html), [quotas](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-connection-quotas.html)).
2. No packet leaves towards B: the subnet's route table has no entry for B's range, so there is nowhere to send it. The caller sees a timeout: `/call/partner` returns HTTP 502 with an `elapsed_ms` near 5000, because the app's client gives up after 5 seconds
   (`app/main.go`, `Timeout: 5 * time.Second`). Expected, not observed.
3. A timeout. A security group with no matching inbound rule drops the packet without an answer (a network ACL looks the same), so it looks like a missing route. A refusal would mean the host was reached and nothing listens. Here the group is the one in front of A's internal ALB, which B's `team` call reaches.
4. Peering: `failed` ([CLI reference](https://docs.aws.amazon.com/cli/latest/reference/ec2/create-vpc-peering-connection.html)). Transit Gateway without NAT: the range is not propagated, with no error and no route
   ([attachments page](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)). With 1:1 NAT rules on both overlapping attachments it can be routed ([guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat.html)); that is a paid add-on and this layer does not build it.
5. B accepts the RAM invitation (with organization sharing off, an account ID receives one). A transit gateway is on RAM's 7-day list
   ([page](https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html)). The layer does the accept with `aws_ram_resource_share_accepter`; run by hand it is `get-resource-share-invitations` then `accept-resource-share-invitation`.
6. B, the owner of the VPC. Billing starts when the owner of the gateway (A) accepts the attachment; a partial hour counts as a full hour ([pricing](https://aws.amazon.com/transit-gateway/pricing/)).

## Steps: what to expect

- **Step 1:** from a torn-down start the plan creates B's VPCs (`opslab-b`, `opslab-overlap`), the partner service and NLB in B, an internal ALB in A with an HTTP:80 listener, and does nothing to xacct. The `enable_probe` apply changes only security-group rules for port 8080.
- **Step 2:** `outputs` prints nulls. `probe.sh a partner` fails fast with a name-resolution error: no toggle is on, so the layer has built no private zone and no record (inference from the layer README; read your own error text). `probe.sh b team` fails the same way.
- **Step 3:** after the apply the accepter in B has already run, so `conn` shows `active` on both sides. `routes`: A's three tables (one public, two private) and B's one table each hold the peer range, via `pcx-...`. `sg`: the partner NLB SG in B admits TCP 80 from `10.60.0.0/16`; the ALB SG in A admits 80 from `10.61.0.0/16`. `dns`: `partner` CNAME in A, `team` in B.
- **Step 4:** the rule source columns change from a CIDR to a group id with the owner account (`<account>/<sg-id>`; the provider accepts that form). `refs` asks each account about its own group that the other side references (A's task group, B's partner group) and prints the referencing VPC and the peering connection (or transit gateway). Whether traffic flows with a reference is an open item (check): if a probe fails and `refs` shows the reference, try `ladder.sh sg` for a stale rule, then return to `cidr`.
  Reachability Analyzer reports `UNKNOWN_PEERED_SGS` for cross-account reference rules (peer groups are treated as inaccessible), so an analysis can look blocked ([codes](https://docs.aws.amazon.com/vpc/latest/reachability/explanation-codes.html)).
- **Step 5:** the swap destroys the peering first. The RAM invitation shows `ACCEPTED` from B; two attachments reach `available` (while waiting for A to accept they show `pendingAcceptance`, the API spelling); the layer associates both with its own route table and propagates both (the default tables are off): `conn` lists the associations, the propagations and the routes (both VPC ranges must show as `active`; it exits 3 if one is absent). For an overlapping VPC AWS says the newly attached VPC's routes are not propagated and the first VPC's route stays, so the range can still show as active through the first attachment: compare the attachment column of the routes with the propagations list, where the newly attached VPC's attachment has no route row. `routes` now shows `tgw-...` instead of `pcx-...`; if it still shows `pcx-...` it says `STALE`.
  `cost.sh 1 1`: Transit Gateway $0.1400 an hour, $0.1600 for one hour and one GB.

## The ladder card

| Rung | Command | Healthy | Unhealthy |
|---|---|---|---|
| 1 Identity | the wrappers (STS) | refusal text names the account | `profile ... is account X but lab.env says ...` |
| 2 Sharing | `ladder.sh conn` | `active` / `available`, invitation ACCEPTED | `pending-acceptance`, PENDING, `failed`, `expired` |
| 3 DNS | `ladder.sh dns`, the app's error | records present for the active toggle | NXDOMAIN fast; a record from the wrong toggle |
| 4 Route | `ladder.sh routes` | every A table has an active route to the current connection | `MISSING`, `DEAD` (blackhole) or `STALE` (an old connection) in A, exit 3 |
| 5 Return route | `ladder.sh routes`, flow logs | B's table has an active route to A's range | `MISSING`, `DEAD` or `STALE` in B; the first packet arrives, the answer has no way back, the connection never completes and B's app log stays empty |
| 6 SG / NACL | `ladder.sh sg` (rules and NACL entries), `refs` | source is the peer range or group; the NACL admits it | a rule or NACL entry that does not admit the source; a reference with no active connection (stale) |
| 7 TLS | `openssl s_client` | not used today (HTTP:80) | n/a |
| 8 Application | probe body, target health | `upstream_status` 200 | 502/503 with a connection made |

## Exercises

1. (a) rung 3: "no such host" means no address was found, so no packet was tried. A "connection refused" after a few milliseconds would instead mean the host was reached and nothing listens (rung 8): read the error text. (b) rung 1, identity. (c) rung 2. (d) rung 7, TLS: the certificate must cover the name called. (e) rung 8: `elbv2 describe-target-health` for the partner NLB's targets in B.
   A common slip: calling (e) a network problem. A 503 with `upstream_status` set means the connection was made.
2. (a) `failed`, visible to the requester for 2 hours; it cannot be accepted, rejected or deleted. (b) without NAT rules, not propagated, silently. (c) PrivateLink (consumer ENIs), a Lattice resource endpoint (Day 8 builds both: traffic never routes between the two ranges), and Transit Gateway 1:1 NAT with a rule on **both** attachments ([guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat.html), [what's new](https://aws.amazon.com/about-aws/whats-new/2026/10/aws-transit-gateway-cloud-wan-1-1-nat/)). The NAT option needs a hub, two attachments ($0.14 an hour in the table), a NAT add-on billed at Regional NAT gateway rates (rate for ap-southeast-1: check) and rules per range; for one TCP service that is more than PrivateLink needs.
3. (a) Peering for two controlled VPCs; `cost.sh 8 5` prints $1.2200 for the Transit Gateway (8 x 0.14 + 5 x 0.02) against $0.0000 an hour for peering (AWS: "no charge to create a VPC peering connection"; same-AZ transfer free, cross-AZ per-GB rate: check, [page](https://docs.aws.amazon.com/vpc/latest/peering/what-is-vpc-peering.html)). Peering also keeps one object to explain. (b) Transit Gateway: hub, route control by the owner, scale up to 5,000 attachments. (c) not peering or a plain Transit Gateway (overlap); PrivateLink or Lattice (Day 8); a Transit Gateway with 1:1 NAT is possible but pays hub, two attachments and a NAT add-on for one service, so it is rejected on cost and complexity.
   Model paragraph: "Chosen: peering. Direction: both ways. Overlap: none. Ownership: each account edits its own routes. Scale: two VPCs, under the SRA's ten. Cost: no charge to create; same-AZ transfer free; cross-AZ transfer: check. Revisit when a third VPC joins."
4. (a) The user guide and the blog state conditions, exclusions and direction; the whitepaper row is a one-cell summary of an older state. Say "stale" in the record only after your live test agrees. (b) `sg_mode=reference` with both flags on, `describe-security-group-references` in both accounts, a probe each way.
   (c) enable on the gateway and on every attachment; inbound rules only; same Region; not across Transit Gateway peering. In this layer `sg_mode=reference` sets `security_group_referencing_support` to `enable` on the gateway and on both attachments (`layers/xacct/tgw.tf`).

## Spaced review

- Item 4: on a public ALB, B's traffic cannot reach it through a private connection because the ALB has only public IPs, so the layer's guard refuses every routed B-to-A toggle unless `alb_internal` is true ("Routed B -> A needs an INTERNAL ALB"). The Day 6 move is what makes today possible.
- Items 1 to 3 are answered in [`RECALL-OPERATOR.md`](../../RECALL-OPERATOR.md) (Days 4 to 6).
