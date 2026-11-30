# Day 8 solutions

Read after you tried. The checkpoint's answer key is a separate file in this folder; `checkpoint2.md` links it in its scoring section, after the test.
Everything here is expected behaviour read from AWS pages and the layer's code; the author has not run it against AWS. "check" marks what the first live run decides.

## Predictions

1. Two: one per provider. The partner NLB's service is owned by B (A to B); the NLB in A with an ALB-type target group has its own service owned by A (B to A) ([SRA](https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html)).
2. `pendingAcceptance` (console: Pending acceptance), or `rejected`, at the provider; the consumer's calls time out ([knowledge centre](https://repost.aws/knowledge-center/connect-endpoint-service-vpc)). In this layer the accepter resource accepts inside the apply, so you see it only if you split the step.
3. No: names map to different physical zones per account. Compare zone IDs (`apse1-az1` style) ([page](https://docs.aws.amazon.com/vpc/latest/privatelink/create-endpoint-service.html)).
4. Something else: the NLB node's private address (proxy protocol v2 would carry client information) ([page](https://docs.aws.amazon.com/vpc/latest/privatelink/create-endpoint-service.html)). The "enforce inbound rules on PrivateLink traffic" setting changes only what the NLB's own security group evaluates (the client's private address when on), not what the app sees ([page](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html)).
5. TCP listener (a TLS listener cannot forward to an ALB-type group); health checks HTTP or HTTPS ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/application-load-balancer-type-target-group-for-network-load-balancer/), [health checks](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/target-group-health-checks.html)).
6. By the resource endpoint's DNS name; the layer puts a CNAME `overlap.opslab.internal` in A's private zone to it ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/vpc-resource-gateways-implementation-patterns-and-use-cases/)).
7. It expired after 12 hours (Lattice types are not on RAM's 7-day list), the principal was disassociated and the invitation can no longer be accepted; B must share again ([page](https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html)).

## Steps: what to expect

- **Step 1:** from a torn-down start the plans build base, service (internal ALB with an HTTP:80 listener, the partner service and NLB in B) and edge on `none`; xacct plans nothing. The `enable_probe` apply changes only security-group rules for port 8080.
- **Step 2:** the two accounts list the same names with IDs in different pairs, or the same pairs by luck; either way compare IDs. The layer's precondition fails if A's and B's subnets share no ID.
- **Step 3:** services `Available`, acceptance required, two zone names each; connections `available`; endpoints `Interface` in both accounts; the NLB's ALB target `healthy` once the ALB answers `/readyz` on port 80. `partner` and `team` records point at the endpoints' DNS names (`ladder.sh dns`). Both probes return 200. `ladder.sh routes` prints `MISSING` for every table and exits 3: no route exists, and none is needed, because the endpoint ENIs sit inside the consumer's own range.
  Whether a pending endpoint has DNS entries before acceptance is "check": the layer reads them after the accepter.
- **Step 4:** the PrivateLink objects are destroyed in the same apply; the Lattice gateway, configuration, share, accepter and endpoint are created. `lattice` shows JSON for the gateway and the configuration in B and `ACCEPTED` in A; `endpoints` shows a `Resource` endpoint in A (the exact type name: check); `probe.sh a overlap` returns 200 once the overlap NLB's task is healthy.
  Open items to write down from your run: did Lattice take the NLB name? did RAM and `Resource` work through Terraform? Did the gateway's DNS mode stay `PUBLIC`?
- **Why the Lattice path works with an overlap:** the traffic enters through the resource gateway's ENIs inside the overlap VPC; the consumer reaches an endpoint in its own range. Nothing routes between `10.60.0.0/16` and `10.60.0.0/16`.

## Exercise 1: decision records (model answers)

Costs from `./day07/cost.sh 730 20` (README price table, AWS public price list published 2026-11-18 to 25; 730 hours and 20 GB): Transit Gateway $102.6000, peering $0.0000 (AWS: no charge to create, same-AZ transfer free; cross-AZ per-GB: check), PrivateLink A to B $37.5760, B to A $37.5760, both $74.9520 (each direction counts its consumer endpoint and its provider NLB), Lattice resource $50.2050+ (gateway rate: check).

(a) Title: A calls the partner API. Status: proposed. Context: one way, TCP/HTTP, non-overlapping ranges, one team each side, a few requests a minute. Options: peering ($0.0000 an hour: AWS states no charge to create; same-AZ transfer free, cross-AZ per-GB rate: check, [page](https://docs.aws.amazon.com/vpc/latest/peering/what-is-vpc-peering.html)); Transit Gateway ($0.14 an hour plus $0.02/GB; for two VPCs adds a hub nobody needs); PrivateLink A to B ($0.0512 an hour: endpoint 2 x $0.013 plus the partner NLB in B $0.0252; $0.01/GB); Lattice resource ($0.0685 an hour). Decision: PrivateLink A to B. Axes: direction one way | overlap none | protocol HTTP over TCP | ownership provider decides who connects | scale one service | cost $0.0512 an hour against $0.0000 for peering and $0.14 for a Transit Gateway: not the cheapest, and the record says it is chosen for exposing one service instead of a route to the whole range. Consequences: no route between ranges; provider accepts each consumer; the NLB and endpoint hours are ours. Revisit when: a third consumer or a second service appears.
(b) The same record in the other direction: a second PrivateLink with the NLB and ALB-type target group in A. Counting every component on each side, the endpoint in B (2 x $0.013) plus the NLB in A ($0.0252) is $0.0512 an hour, the same as the A-to-B half (endpoint in A plus the partner NLB in B); both ways is $0.1024 an hour.
(c) Lattice resource (or PrivateLink with an NLB). Overlap rules out peering and a plain Transit Gateway (a Transit Gateway with 1:1 NAT rules on both attachments would route it, as a paid add-on billed at Regional NAT gateway rates (rate: check) on top of $0.14 an hour for two attachments: rejected for one service on cost and complexity ([guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat.html), [pricing](https://aws.amazon.com/transit-gateway/pricing/))); protocol is plain TCP; ownership: B shares by RAM, A must accept within 12 hours.
A good record states one rejected option and why. "Revisit when" must be a number or an event.

## Exercise 2

(a) `pl-probe.sh services` lists the provider's zone names; `azids` maps names to IDs in each account; pick consumer subnets whose ID is in the provider's list, or enable the zone on the NLB. (b) A's endpoint state and B's connection state (`conns`): `pendingAcceptance` or `rejected`; B accepts. (c) A name is not an ID.

## Exercise 3

In order: port and TCP listener, health-check protocol and path, the ALB's group admits the NLB's group on both ports, then the limits. A failing check shows in `pl-probe.sh nlb` as a reason code. Blog versus pages: the layer sets HTTP explicitly; record whether the console allowed it.

## Exercise 4

`./day07/cost.sh 730 100`: Transit Gateway $104.2000; PrivateLink A to B $38.3760, B to A $38.3760, both $75.7520; Lattice resource $51.0050+; Lattice service `$23.7250+` (a rate missing). (a) Every row with an hourly charge is over $15; both ways is $60.75 over. (b) peering (cross-AZ per-GB rate), the Lattice rows and the NAT row (rates missing, marked `+`). (c) 15 / 0.1024 is about 146 hours, before any other cost.

## Spaced review

- Item 4: a PrivateLink path has no route and no return route (rungs 4 and 5 do not apply: `ladder.sh routes` says `MISSING` and that is expected). New checks appear: the provider's acceptance of the connection, and zone-ID agreement between the endpoint and the service. Security groups still apply on the endpoint and the NLB.
- Items 1 to 3 are answered in [`RECALL-OPERATOR.md`](../../RECALL-OPERATOR.md) (Days 6 and 7).
