# Checkpoint 2 answer key

Do not open this before the 40 minutes of [`checkpoint2.md`](../../content/checkpoint2.md) are over. Marks are in brackets; a point is whole or zero unless the key says otherwise. Facts come from the pages linked on the day files; "check" marks what no page settled.

## 1. Accounts and teardown [4]

(a) The line starts `CLEAN for account A:` and ends "account B was NOT checked (ENABLE_ACCOUNT_B=false)"; exit 0 [1]. It does not claim anything about B [1].
(b) The B provider is configured only while the flag is true; flipping it first would strand B resources in state, so the scripts refuse and tell you to destroy first [2].

## 2. Load balancer and deploys [6]

(a) The ALB idle timeout (60 s default) must be shorter than the app's keep-alive (75 s here) [2]; the wrong order gives 502s from the ALB [1].
(b) The production rule must send 100% to blue [2]; `layers/service/check-live-blue.sh` (run by `up.sh` before a service apply) [1].

## 3. Certificates [8]

(a) The certificate is in use by an integrated service, and the validation CNAME is still in place [2].
(b) 2027-01-10 plus 198 days is **2027-07-27** [2]; renewal starts 45 days earlier, **2027-06-12** [2].
(c) `us-east-1` [2].

## 4. Rolling out WAF [8]

(a) Count mode [1]; read the logs and labels [1]; add a narrow exception (a label match with a NOT on a known-good attribute, at a later priority than the group) [1]; then Block, with Count as the way back [1].
(b) A managed rule group silently ignores an override whose rule name is invalid (names are case-sensitive) [1]; confirm in the log that the rule now counts [1].
(c) `us-east-1` [2].

## 5. The Day 6 move [6]

(a) Edge to `origin_mode=none`; then service with `alb_internal=true` and `ingress_mode=vpc_origin`; then edge to `origin_mode=vpc_origin` [3, one each].
(b) 55 + 55 = 110 against the default quota of 60 [1]; the error is `Client.RulesPerSecurityGroupLimitExceeded` [1]. One way out: use one port only, or request a quota increase, or use the service-managed group instead of the list after the VPC origin exists (any one) [1].

## 6. Read this output [12]

(a) Rung 2, sharing / acceptance [2]; the line `pcx-0abc   pending-acceptance` as seen from B (the accepter has not accepted) [1].
(b) No. A connection that is not `active` carries nothing, so no packet reaches B and no HTTP request reaches the partner app, whose log stays empty [3: 1 for no packet, 2 for the reason]. A's client times out.
(c) The app's own client gives up after 5 seconds, so about 5000 ms means no answer came back (dropped, not refused) [1]. A failure after 12 ms is fast either way: the error text decides. "No such host" means DNS (rung 3); "connection refused" means the host was reached and nothing listens (rung 8). Either reading with its text scores [1].
(d) The partner NLB's group admits `10.60.0.0/16`, A's range, so it would admit the first packet; no packet arrives, because the connection is not active [2].
(e) Accept the request in account B (accepter) [1]; a cross-account request expires after 7 days if nobody accepts it [1] (then A must create a new one).

## 7. Routed connections [8]

(a) Peering: `failed` [1]; Transit Gateway without NAT: the range is not propagated, silently, with no error [2]. Full marks also for adding that 1:1 NAT rules on both attachments can route it (paid add-on) ([guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat.html)); that addition is not required.
(b) `<account-id>/<sg-id>` [1]; the connection is `active` [1] and both VPCs are in the same Region [1].
(c) Inbound rules only [1]; enabled on the gateway and on each attachment [1].

## 8. PrivateLink [8]

(a) Provider: an NLB, an endpoint service on it, allowed principals, acceptance [2]. Consumer: an interface endpoint to the service name in its own subnets [1].
(b) Two, one per provider [1].
(c) Compare zone IDs [1]; names map to different physical zones per account [1].
(d) The endpoint's state in the consumer's account [1] and the connection state in the provider's account (pending acceptance or rejected, in any spelling; the provider must accept) [1].

## 9. An NLB in front of an ALB [8]

Two marks each; the order is not scored, only that all four distinct checks are named with what you look at: (1) the NLB listener is TCP and the target group's port equals an ALB listener port; (2) the health check uses HTTP or HTTPS with a path that answers (`/readyz`); (3) the ALB's security group admits the NLB's security group on the target port and the health-check port; (4) the limits: same VPC and account, IPv4 only, one ALB per group.

## 10. VPC Lattice resources [6]

(a) The consumer reaches an endpoint ENI in its own range and the traffic enters through the resource gateway's ENIs in the provider VPC; no route joins the two ranges [2].
(b) 12 hours (Lattice types are not on RAM's 7-day list) [1]; then the principal is disassociated and the invitation cannot be accepted, so the share must be recreated [1].
(c) Outbound traffic from the gateway to the resource [2].

## 11. Draw the path [12]

Marks: up to **8** for hops (1 mark per hop, counted only when its proof is named: a log, metric, state or command), **2** for putting the hops in the right order, **2** for saying that no route joins the two ranges (the endpoint's ENIs sit inside B's own range). Name at least eight hops to reach 8. A full list:
1. Partner task in B: the app log; the `probe.sh b team` body (`upstream_status`, `elapsed_ms`).
2. Private zone `opslab.internal` in B: `ladder.sh dns` (CNAME `team`); a fast "no such host" error if absent.
3. Endpoint ENIs in B's subnets: `pl-probe.sh endpoints` (state `available`), the endpoint's security group.
4. The connection to A's service: `pl-probe.sh conns` (available; pending acceptance or rejected means timeouts).
5. Endpoint service in A: `pl-probe.sh services` (state, allowed principal is B's account).
6. NLB in A (TCP:80, with a security group): NLB metrics, `pl-probe.sh nlb`.
7. ALB-type target group: target health `healthy` in `pl-probe.sh nlb`.
8. Internal ALB listener 80: the ALB access log line.
9. Target group of the app: `describe-target-health`.
10. App task in A: app log, ECS service events.
Accept equivalent evidence (CloudWatch metric names, flow logs). Zone-ID agreement between the endpoint and the service may count as a hop.

## 12. Defend a design [14]

(a) **PrivateLink in both directions** (two endpoint services, one per provider) [3]. Equally accepted, with the same marks, if (b) to (e) are defended on the same evidence: **VPC Lattice** services with a service network (any direction, overlap works; $0.0325 an hour per service as given; built by hand in this course, so say what is unverified). A VPC Lattice **resource** endpoint covers one direction only and scores (a) only when both directions are covered. A Transit Gateway with 1:1 NAT does not score (a): it needs a NAT add-on whose rate is not given, so its cost cannot be stated.
(b) Peering refuses the overlap (`failed`) [1]. Transit Gateway does not propagate it unless 1:1 NAT rules exist on both attachments, a paid add-on billed at Regional NAT gateway rates on top of $0.14 an hour for two attachments, with rules to keep for each of three unknown partner ranges, so it is rejected on cost and complexity [1]. (If you chose Lattice, the reason PrivateLink is out replaces one of these two points; any reasoned rejection scores.)
(c) One mark each: direction (one way per service, so two services) | overlap (works, no routing between ranges) | protocol (HTTP over TCP through an NLB; Lattice service: HTTP) | ownership (each provider decides who may connect, acceptance required; Lattice: owner shares by RAM) | scale (an endpoint per consumer; 50 interface endpoints per VPC by default, adjustable; Lattice: services are shared to many accounts) | cost (below) [6].
(d) PrivateLink: two endpoints x 2 zones x $0.013 = $0.052, plus an NLB in each account, 2 x $0.0252 = $0.0504, = **$0.1024 an hour** [1]; x 730 = **$74.75** before data and capacity units [1]. (Counting only the NLB in A, $0.0772 an hour and $56.36, misses the provider NLB in B that the A-to-B service needs: accept it only with that stated.) Lattice: 2 services x $0.0325 = **$0.065 an hour** (at least: data and target-group costs are not given), x 730 = **$47.45** [1 + 1]. Accept a figure within a cent for your own choice.
(e) Any measurable item: connection states, NLB target health, a trigger such as a fourth consumer, a partner needing UDP or a non-TCP protocol, or a month's bill over $15 [1].
