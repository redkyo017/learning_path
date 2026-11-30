# xacct: cross-account connectivity (Days 7 and 8)

Connects account A (team) and account B (partner) one way at a time. Every
toggle is off by default, needs `enable_account_b = true`, and bills while it
exists. Nothing in this layer is created, and no AWS call is made, with
everything off.

Reads (local remote state): `../base` always, `../service` only for peering,
TGW and PrivateLink (the ALB and the partner NLB). Nothing reads xacct state.
`./tf.sh base apply` and `./tf.sh service apply` (or `./up.sh day7`) first; `service` with `enable_account_b = true` (it
owns the partner NLB and its SG) and, for peering or TGW, `alb_internal = true`.

## Running it

Run every command from `aws_devops_sre/operator/labs/` through `./tf.sh` (it checks the accounts, builds the identity variables from `lab.env`, applies the current day's settings from `labs/out/day`,
then `labs/out/xacct.local.tfvars` if you made one, then any `-var` you pass). Do not run bare `terraform apply`. Do not create a `terraform.tfvars` here: `tf.sh` warns about it because Terraform would load it behind the script's back.
Example: `./tf.sh xacct apply -var enable_peering=true`. A `-var` is forgotten on the next call, so pass the toggle you want on every call. Do not keep xacct toggles in a local tfvars file.

## Toggles

| Toggle | Builds | Directions |
|---|---|---|
| `enable_peering` | peering A (requester) -> B (accepter resource), routes, SG rules | both |
| `enable_tgw` | TGW in A, RAM share to B, attachments, explicit route table, routes, SG rules | both |
| `enable_privatelink` | endpoint service on the partner NLB (B) + endpoint in A; NLB (ALB-type target) + endpoint service in A + endpoint in B | both |
| `enable_lattice_resource` | overlap workload + NLB, resource gateway, resource configuration, RAM share, resource endpoint in A | A -> overlap VPC in B |
| `enable_lattice_service` | NOT IMPLEMENTED: fails with a precondition (see below) | |

Rules enforced by a precondition (one message each, no half-built plan):

- every toggle needs `enable_account_b = true`; with B off all toggles must be off and all outputs are null;
- at most one of peering, TGW, PrivateLink, Lattice (the Lattice pair may combine);
- every B -> A toggle (peering, TGW, PrivateLink) needs the service ALB's main listener to be HTTP on port 80: set `cert_arn = ""` in the service layer for Days 7-9 (edge `origin_mode = none` first, then service, so the VPC origin stops using the ALB first). With a certificate the main listener is HTTPS 443, an internal ALB has no port-80 redirect, and the app calls `http://team.<name_prefix>.internal`, which no public certificate can cover;
- routed modes also need the service layer with `ingress_mode = vpc_origin` and `alb_internal = true`;
- routed B -> A (peering, TGW) needs an INTERNAL ALB (`alb_internal = true`): a public ALB has only public IPs;
- peering, TGW and PrivateLink need the service layer outputs `alb_arn`, `alb_dns_name`, `alb_sg_id`, `listener_arn`, `partner_nlb_arn`, `partner_nlb_dns_name`, `partner_nlb_sg_id` (all absent, not null, until service ran with B on: Terraform does not store null root outputs, so the key is simply missing);
- TGW needs the same AZ IDs in A and B; PrivateLink and Lattice need at least one AZ ID in common between consumer and provider subnets;
- `enable_lattice_resource` needs `image_tag` (a tag already in A's ECR) and the base outputs for the overlap VPC.

`sg_mode`: `cidr` (default) or `reference`. It chooses what the A <-> B ingress
rules name as the source: the peer VPC CIDR, or the peer's task SG written
`<account>/<sg-id>`. `reference` over peering is documented; over TGW it is an
EXPERIMENT (unconfirmed for two accounts): the SG-referencing flags are set to `enable` on the gateway and
both attachments only when you choose it. PrivateLink and Lattice have no SG
reference, so `sg_mode` has no effect there.

## Friendly names

One private zone `<name_prefix>.internal` per VPC, each created in the account
that owns the VPC (no cross-account association). Records that exist per toggle
(CNAME, TTL 30):

| Toggle | Zone in A | Zone in B |
|---|---|---|
| none | no zone | no zone |
| peering, TGW | `partner` -> partner NLB DNS name | `team` -> ALB DNS name |
| PrivateLink | `partner` -> endpoint (A) DNS name | `team` -> endpoint (B) DNS name |
| Lattice resource | `overlap` -> resource endpoint DNS name | no zone |

A name with no toggle has no record and resolves to nothing (NXDOMAIN).
Contract outputs: `connection_type` (`peering|tgw|privatelink|lattice`),
`connection_id` (peering connection, TGW, the A -> B endpoint, or the Lattice
resource configuration), `a_to_b_url`, `b_to_a_url`; all null when nothing is on.

## Switching toggles (Day 7 -> Day 8)

Each A <-> B rule and route is ONE resource whose source or target depends on
the active toggle and `sg_mode` (routed.tf), so flipping peering -> PrivateLink
-> TGW, or cidr -> reference, in a single apply updates or replaces the same
address instead of creating two identical rules in parallel (EC2 rejects a
duplicate rule). Sequential offline test runs prove the swaps peering ->
PrivateLink -> TGW -> reference -> peering. A cidr <-> reference switch replaces
the rule (EC2 cannot change a rule's source type in place). The guard still
allows only one connection at a time, so the old one is destroyed in the same
apply. Reference rules wait for the peering accepter or the TGW attachment
accepter (a reference needs an active connection) and are removed before it on
destroy. Without the merge, swapping needed a separate off-apply.

A peering <-> TGW swap deletes the old connection first, so both directions are
down until the new one is up. A reference rule goes stale when its connection
is deleted, and a reference -> reference swap across connections keeps the same
rule address, so `terraform_data.conn_key` (`replace_triggered_by`) recreates
the reference rules whenever the connection changes. If in doubt, go through
`sg_mode = cidr` first.

## Accept steps (all explicit)

| Step | Who | Window |
|---|---|---|
| Peering request | B (`aws_vpc_peering_connection_accepter`) | 7 days, fixed |
| TGW RAM invitation | B (`aws_ram_resource_share_accepter`) | 7 days (transit gateways are on RAM's 7-day list) |
| TGW attachment | A (`..._vpc_attachment_accepter`) | no window found: check |
| Endpoint connections | provider side (`aws_vpc_endpoint_connection_accepter`) | no expiry found: check; until accepted the endpoint is `pendingAcceptance` and calls time out |
| Lattice RAM invitation | A (`aws_ram_resource_share_accepter`) | 12 HOURS (Lattice is not on the 7-day list); then the principal is disassociated and the share must be recreated |

One `apply` does every step within seconds. The windows matter when you split a
step out by hand to watch `pending-acceptance`. Org alternative for TGW (not
used; the spec keeps RAM org sharing off): with sharing enabled and B in the
org there is no invitation, so drop the accepter and share to the org or OU.

## Cost (ap-southeast-1, README price table)

| Toggle | While on | Notes |
|---|---|---|
| peering | $0/h in the sources seen | no ap-southeast-1 rate retrieved: check; data transfer between AZs/VPCs applies |
| TGW | 2 attachments x $0.07 = $0.14/h + $0.02/GB | the VPC owner pays its attachment; billing starts at accept; a TGW itself has no hourly line in the table |
| PrivateLink | 2 endpoints x 2 AZs x $0.013 = $0.052/h + NLB in A $0.0252/h + LCU = about $0.08/h; $0.01/GB | endpoint services have no hourly line in the table |
| Lattice resource | resource endpoint $0.026/h + overlap NLB $0.0252/h + task $0.0123/h + public IP $0.005/h = about $0.07/h | resource gateway hourly rate not in the table: check; the $0.13/h "resource in a service network" applies to the stretch, not here |
| private zones | not in the README price table: check (Route 53 pricing) | created only while some toggle is on |

Destroy the same day. Cap for the whole course is $15.

## Teardown

Order: xacct down BEFORE service (xacct owns rules on the service SGs and an NLB
that targets the ALB; an ALB cannot be deleted while registered in a target
group), and before base. Keep `enable_account_b = true` while destroying so B
resources are removed by the B provider; flip it only afterwards. Inside the layer
Terraform removes endpoints before their services and the NLB listener before
the target group. An ALB cannot be deleted while it is registered in an ALB-type
target group, so flipping `alb_internal` (which replaces the ALB) with
PrivateLink on fails: turn `enable_privatelink` off and apply xacct, flip and
apply service, then turn PrivateLink on again (peering and TGW rules follow the
new ALB SG on the next xacct apply). Verify nothing billable
survives in B.

```
./tf.sh xacct destroy
```

Run it while `enable_account_b` is still true (or use `./down.sh`).

If the ALB listener is already gone (service destroyed first), `./tf.sh xacct destroy`
cannot refresh the listener data source: turn the toggle off and apply instead.
Empty or null DNS lists never break a destroy (the postconditions use `try`).

## Overlapping CIDR: what this layer does and does not do

The overlap VPC in B uses the same range as VPC A, and nothing here routes to it: no peering or Transit Gateway attachment is made to it,
and A reaches its workload only through the Lattice resource endpoint. A route cannot work on its own, because a VPC delivers traffic for
addresses inside its own range locally ([AWS](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat-how-it-works.html), read 2026-11-30).

Transit Gateway **managed 1:1 NAT** is a real routed option: you translate *each* overlapping attachment to its own NAT range, from RFC 1918 or
100.64.0.0/10, with the same prefix length, and the gateway rewrites source and destination. It is a paid add-on billed at standard Regional NAT
gateway hourly and data-processing rates ([TGW pricing](https://aws.amazon.com/transit-gateway/pricing/); the ap-southeast-1 rate is not in the
course price table: check). The course matrix rejects it for the overlap case on cost and complexity (a second paid component on top of two attachment-hours,
NAT ranges to plan, routes for the NAT ranges in each VPC), not because routing is impossible. This layer has no toggle for it.

## Lattice service: why it is not implemented

`enable_lattice_service` fails with "not implemented in this layer" and the
service path is the Day 8 stretch, done by hand. It needs a service network,
service, listener, target group, VPC association with the Lattice prefix list
(`com.amazonaws.ap-southeast-1.vpc-lattice`) on the SGs, a RAM share and an
accept; [Day 8](../../../content/day08.md) leaves several of those as "check" (SG on Lattice ENIs, share
type through Terraform) and they cannot be proved offline. A wrong layer is
worse than a documented manual exercise.

## Confirmed vs "check"

Confirmed in [Day 7](../../../content/day07.md) and [Day 8](../../../content/day08.md): peering accept/expiry/routes/DNS
options; TGW share, accept states, same-AZ-ID attachments, no propagation of an
overlapping CIDR; RAM windows; PrivateLink AZ-ID matching, acceptance, ALB-type
target group rules (TCP listener, HTTP/HTTPS health check, NLB SG created with
the NLB); Lattice resource flow and gateway SG semantics.

Check on the first live run (written down, not guessed):

- `sg_mode = reference` over peering actually admits traffic: the provider accepts the `<account>/<sg-id>` form (settled in [Day 7](../../../content/day07.md)), but confirm with `describe-security-group-references` after the first live apply.
- SG referencing over TGW across accounts (a blog says possible; the pages disagree, see [Day 7](../../../content/day07.md)).
- Lattice accepts an internal NLB `*.elb.amazonaws.com` name as a domain target (no AWS page says so, see [Day 8](../../../content/day08.md)); `resource_config_dns_resolution` change semantics (the user guide says it can change; whether provider 6.74.0 updates in place is check; never changed here).
- RAM through Terraform for a Lattice resource configuration ARN; `vpc_endpoint_type = "Resource"` value. The overlap name is read from `data.aws_vpc_endpoint_associations` (the endpoint's DNS name is available "at the association level"); a postcondition stops the apply if that list is empty.
- The endpoint creation waits for, and succeeds in, `pendingAcceptance`. PrivateLink CNAMEs are read from `data.aws_vpc_endpoint` after the connection accepter; a postcondition stops the apply if `dns_entry` is empty (whether a pending endpoint has DNS entries: check).
- Peering and endpoint-service hourly rates, resource gateway rate, hosted zone rate (see Cost).
- Gateway and NLB rules use the overlap VPC CIDR because SG references on Lattice ENIs are unconfirmed.

## Tests (offline)

```
terraform init -backend=false
terraform test
```

The tests use mocked providers and make no AWS calls.

Covers each toggle alone in both `sg_mode` values, illegal combinations, B off,
base and service state empty or with keys omitted (a missing state FILE fails earlier with Terraform's own error, before any check), internal vs public ALB,
HTTPS listener refused for all three B -> A toggles, AZ-ID mismatch, sequential toggle swaps, outputs per toggle and null when off.
