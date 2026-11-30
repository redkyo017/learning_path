# Day 7 — Cross-account I: routed connections (peering and Transit Gateway)

Time: 180 minutes (limit 180). Order: start lab step 1 (the apply prompts need you; nothing is assumed to be up from an earlier day, because every day ends with `down.sh`), do the spaced review (15) while it applies, then the concepts.

| Block | Min |
|---|---|
| Spaced review (while step 1 applies) | 15 |
| Concepts (this file) | 35 |
| Build and break: steps 1 to 6 (8 + 6 + 14 + 8 + 14 + 10 = 60) and exercises 1 to 4 (5 + 4 + 6 + 4 = 19), plus 6 for apply waits that reading does not cover (the Transit Gateway swap) | 85 |
| Blind fault (step 7) | 25 |
| Self-check and teardown (start `./down.sh` first and tick the "Done when" list while it runs; the destroy time is not measured, so write down any overrun) | 20 |

You need account B (Day 0) with its own budget (`./day00/create-budget.sh B YOUR_EMAIL`, checked by `doctor.sh`) and `ENABLE_ACCOUNT_B=true` in `lab.env`, and the image from Day 2 (`./build-push.sh` once). A domain is not used today: Days 7 to 9 run the ALB on HTTP port 80 whether or not you have one, because the app calls `http://team.opslab.internal` and no public certificate can cover `.internal`.
Account B comes from AWS Organizations. If your personal account is on the AWS Free plan, joining an organization moves it to the paid plan automatically ([plans page](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html)), and the [Free Tier Terms](https://aws.amazon.com/free/terms/) ("Last Updated: July 9, 2025", read 2026-11-29) say that a Free Plan account that enrolls in Organizations "will no longer be able to use or earn credits offered under the Free Tier". The sentence names Free Plan accounts; the page does not say management or member account, nor what happens to a Paid Plan account's remaining sign-up credits (check). Day 0 had you decide this already.

## Why this matters

At work your service calls another team's account and another team's service calls you back. When that call times out, the cause can be in six places and two accounts, and the symptom is the same in all of them: nothing comes back.
A routed connection (peering or Transit Gateway) is the first thing people reach for, and it fails in quiet ways: a route that is missing, a firewall rule that does not admit the caller, a name that resolves to nothing, an acceptance nobody clicked. Today you build the connection both ways and learn to climb a fixed ladder of checks, one rung at a time, so you never guess.

Cost: AWS says there is "no charge to create a VPC peering connection" and that same-AZ transfer over it is free, with charges for transfer across Availability Zones ([page](https://docs.aws.amazon.com/vpc/latest/peering/what-is-vpc-peering.html), read 2026-11-30); the cross-AZ per-GB rate: check. Transit Gateway with two attachments costs $0.14 an hour plus $0.02 per GB (README price table, AWS public price list published 2026-11-18 to 25). Both stay up for about an hour today: `./day07/cost.sh` prints the arithmetic. Destroy the connection the same day.

## Predict first

Write these in a scratch file before you run anything. Answers: [`SOLUTION.md`](../labs/day07/SOLUTION.md), section "Predictions".

1. Account A asks for a peering connection to account B. In which state does it sit until B acts, and what happens if nobody acts for a week?
2. Peering is `active`, but A's route tables hold no route to B's range. A calls the partner service. Does any packet leave A's subnet towards B? What does the app's `/call/partner` print (read the `elapsed_ms`)?
3. Both routes exist, but the security group in front of A's internal load balancer has no inbound rule for B's range on port 80, and B calls `team`. Timeout or "connection refused"? Why?
4. A's VPC is `10.60.0.0/16` and B holds a second VPC with the same range. What state does peering report for it, and what does a Transit Gateway do with it when no NAT is configured?
5. A shares a Transit Gateway by RAM to another account while organization sharing is off. What must B do before it can attach a VPC, and how long does that offer last?
6. Who pays for the Transit Gateway attachment of B's VPC, A or B? When does the charge start?

## Core concepts

### The ladder: eight rungs, always in this order

The ladder has these layers: **identity, sharing/acceptance, DNS, route, return route, security group/NACL, TLS, application**. Climb them in order and stop at the first rung that fails. Each rung has one piece of evidence:

| Rung | Question | Evidence | Wrong answer looks like |
|---|---|---|---|
| 1 Identity | Is this the account and role I think? | `sts get-caller-identity` (the wrappers check it) | AccessDenied, wrong account |
| 2 Sharing / acceptance | Did the other side accept? | `ladder.sh conn`: peering state, attachment state, RAM invitation | `pending-acceptance`, invitation PENDING |
| 3 DNS | Does the name resolve, to which address? | `ladder.sh dns`; the app's error text | NXDOMAIN, public address |
| 4 Route | Is there a route to the peer range in every table that needs it? | `ladder.sh routes` (forward) | `MISSING`, `DEAD` or `STALE` in A |
| 5 Return route | Can the peer answer? | `ladder.sh routes` (B's table); VPC flow logs on B's side | the first packet reaches B, the answer has no way back, the connection never completes and B's application log stays empty |
| 6 SG / NACL | Does a rule admit the source? | `ladder.sh sg` (security-group rules and network ACL entries, both directions), `refs` | timeout with routes right |
| 7 TLS | Does the certificate cover the name? | `openssl s_client` (not used today: HTTP) | handshake failure |
| 8 Application | Does the service answer? | `/call/NAME` body, target health | 5xx with a connection made |

A **timeout** means no answer came back: no route, no return route, a security group or a network ACL cannot be told apart from outside. A **refusal** means the host was reached and nothing listens there. Both a refusal and a failed name lookup come back fast, so read the error text, not only the time: "no such host" is DNS (rung 3), "connection refused" is a reached host with nothing listening (rung 8). `elapsed_ms` near 5000 in the app's answer is its own 5-second client timeout.

### VPC peering

- One request, one acceptance, and **each owner adds its own routes**. The accepter VPC may be in another account and cannot overlap the requester's range ([how peering works](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html)).
- A cross-account request stays `pending-acceptance` and expires after 7 days (same page; [quotas](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-connection-quotas.html)). Overlap makes the state `failed` ([CLI reference](https://docs.aws.amazon.com/cli/latest/reference/ec2/create-vpc-peering-connection.html)).
- No transitive routing and no edge-to-edge routing through the peer's internet gateway, NAT, VPN or gateway endpoints (basics page). You cannot query the peer's Amazon DNS server.
- The DNS option decides whether a peer's public DNS name resolves to its private address. Each VPC owner sets its own side ([DNS page](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-dns.html)). This course does not need it: the app uses the private-zone names `partner.opslab.internal` and `team.opslab.internal`.
- Peering carries traffic only while both sides have a route. With a route in one table only, the first packet can arrive but the answer has no way back, so the connection never completes (the application behind it never sees a request).

### Security groups across the boundary

- **Over peering** a rule can name the peer's group as `<account-id>/<sg-id>` in the same Region, the connection must be `active`, and peer groups do not appear in the console picker ([page](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-security-groups.html)). EC2 checks only that the group exists, so IAM policies naming the referenced group have no effect ([page](https://docs.aws.amazon.com/vpc/latest/userguide/security-group-rules.html)). With a middlebox in the path a reference does not admit the traffic.
- **Over Transit Gateway** references work in **inbound rules only**, and only when the feature is on for the gateway **and** the attachment ([attachments page](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)). The launch blog lists a cross-account case in a shared-VPC design ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/)). For two separate accounts like yours it is unconfirmed: in this course `sg_mode=cidr` is the default and `reference` over Transit Gateway is a labelled experiment.
- A reference goes stale when its connection is deleted. `describe-security-group-references` shows who references a group.

### Transit Gateway shared by RAM

- The owner (A) creates the gateway and shares it with RAM; the receiving account creates the VPC attachment; the owner accepts it unless auto-accept is on ([knowledge centre](https://repost.aws/knowledge-center/transit-gateway-vpc-cross-account)). This layer leaves auto-accept **off**, so you see the attachment in `pendingAcceptance` (the API spelling; the console shows "Pending acceptance"; a peering connection uses `pending-acceptance`).
- **RAM without Organizations:** the principal is an account ID; the receiver gets an **invitation** and must accept it. A transit gateway is on RAM's 7-day list; types not on the list get 12 hours ([invitations page](https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html)). With Organizations sharing on there would be no invitation; the spec keeps it off so you see the step.
- The first attachment from B needs `iam:CreateServiceLinkedRole`, or it fails with Access Denied (knowledge-centre page above).
- **Attaching adds no routes.** You add a route to the peer range in every VPC route table that needs it, in both accounts. One attachment subnet per AZ that holds workloads; A's private subnets are the attachment subnets here ([attachments page](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)).
- **Overlap without NAT is silent:** when an identical or overlapping VPC is attached, the routes of the newly attached VPC are not propagated and the first VPC's route stays; there is no error (same page). In the routes list the range can still show as active through the first attachment: the newly attached VPC's attachment has no row.
- **Overlap with 1:1 NAT is possible since October 2026.** AWS announced managed 1:1 NAT on Transit Gateway attachments ([what's new](https://aws.amazon.com/about-aws/whats-new/2026/10/aws-transit-gateway-cloud-wan-1-1-nat/): "connect private networks with overlapping IP address ranges without the need for renumbering, deploying a NAT appliance, or writing return-traffic rules"). The [guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat.html) says that without it two networks with the same ranges "can't communicate over a shared transit gateway unless one network is re-addressed or NAT appliances are deployed"; with it you map a range on each attachment to a NAT range, IPv4 only, same prefix length, and not on an attachment with appliance mode on. When two ranges are identical **both** attachments need a rule, or the unmapped side replies to an address inside its own range ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-11-nat-on-aws-transit-gateway-and-aws-cloud-wan/)). It is a paid add-on: "billed at standard Regional NAT Gateway hourly and data processing rates" ([pricing](https://aws.amazon.com/transit-gateway/pricing/)); that rate for ap-southeast-1 is not in the README price table (check). This course's layer does not build it, and the overlap VPC is deliberately not attached; whether the feature works for an attachment shared across accounts: check.
- A transit gateway does not resolve custom private-zone names of attached VPCs (same page): that is why each VPC owns its own zone here.
- This layer turns the default route-table association and propagation **off**, creates one explicit route table, and associates and propagates both attachments itself (`layers/xacct/tgw.tf`). The default (on) would join every future attachment into one open mesh, and segmenting later means re-associating each attachment (from the Transit Gateway guidance and the [attachments page](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)).
- **Billing:** the VPC owner pays its attachment hour from the moment the owner of the gateway accepts it; a partial hour is a full hour; data processing is per GB from a VPC to the gateway ([pricing](https://aws.amazon.com/transit-gateway/pricing/)). That page's worked example uses another Region ($0.05 per attachment-hour); this course uses the README price table for ap-southeast-1.

### Choosing between them (a first cut; Day 8 adds PrivateLink and Lattice)

| Axis | Peering | Transit Gateway |
|---|---|---|
| Direction | both ways, one object | both ways, hub |
| Overlap | refused (`failed`) | not propagated, silent; routable only with 1:1 NAT rules on both attachments (paid add-on) |
| Scale | 50 per VPC (adjustable to 125) | up to 5,000 attachments per transit gateway |
| Ownership | each owner edits its own routes | owner controls gateway route tables; consumer cannot edit them |
| Cost here | no charge to create; same-AZ transfer free; cross-AZ per-GB rate: check | $0.07 per attachment-hour (two attachments) + $0.02/GB |

The SRA says peering may be used when both VPCs are controlled and fewer than 10 are connected; otherwise use Transit Gateway ([page](https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html)). Sources for the quotas: [peering quotas](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-connection-quotas.html); the 5,000 figure is per transit gateway ([quota page](https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html): "Attachments per transit gateway: 5,000", adjustable); the older [whitepaper](https://docs.aws.amazon.com/whitepapers/latest/aws-vpc-connectivity-options/amazon-vpc-to-amazon-vpc-connectivity-options.html) says "per Region" and is stale on this.

## AWS guidance

### Recommendations

1. **Use peering for two controlled VPCs with non-overlapping ranges**; move to Transit Gateway when you connect ten or more, or need central route control ([SRA network](https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html)).
2. **Add routes on both sides and test both directions.** Each owner edits its own tables ([peering basics](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html)); attaching to a gateway adds no routes ([attachments](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)).
3. **Reference peer security groups over peering; use CIDR rules over Transit Gateway unless both flags are on and you have tested it** ([peering SGs](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-security-groups.html), [TGW attachments](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)).
4. **Decide Transit Gateway segmentation before the first attachment.** The default route-table association and propagation are on, which makes an open mesh ([attachments](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html); this layer sets them off explicitly).
5. **Diagnose with Reachability Analyzer before you change anything.** Cross-account analysis needs Organizations trusted access ([page](https://docs.aws.amazon.com/vpc/latest/reachability/multi-account.html)); in this course you start analyses as account A, not as the diagnosis role.

### Use cases

- **Team app calls a partner API and the partner calls a webhook back, both private, no overlap:** peering, one object, both directions ([peering basics](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html)). That is today's first half.
- **Shared services hub with three or more VPCs across accounts:** a Transit Gateway shared by RAM; the owner controls the route tables ([prescriptive guidance](https://docs.aws.amazon.com/prescriptive-guidance/latest/integrate-third-party-services/architecture-3-1.html)).
- **An acquired network reuses your range and both hang off one hub:** Transit Gateway with 1:1 NAT rules on both overlapping attachments ([guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat.html)); the add-on is billed like a Regional NAT gateway ([pricing](https://aws.amazon.com/transit-gateway/pricing/)).
- **Replace a peering mesh without dropping sessions:** switch both routes of a pair together and keep the peering until the hub is verified (skill `transitgateway`, reference `migrating-from-vpc-peering.md`).

### Practice

- [Attach a VPC to a Transit Gateway in another account](https://repost.aws/knowledge-center/transit-gateway-vpc-cross-account): share, accept, attach, accept the attachment. Step 5 is this flow.
- [Troubleshoot a peering connection](https://docs.aws.amazon.com/vpc/latest/peering/troubleshoot-vpc-peering-connections.html): a checklist for any timeout between two VPCs.
- [Troubleshoot cross-account Transit Gateway issues](https://repost.aws/knowledge-center/transit-gateway-cross-account-issues).
- A workshop for peering and Transit Gateway: the search found no page (check).

## Evidence map

| Hop or question | Evidence | Command (read-only) |
|---|---|---|
| What is on? | connection type and id | `./day07/ladder.sh outputs` |
| Accepted on both sides? | peering state, attachment state, gateway route-table associations, propagations and routes, RAM invitation seen from B | `./day07/ladder.sh conn` |
| Same AZ IDs in A and B? | AZ name and AZ ID per subnet | `./day07/ladder.sh az` |
| Does the name resolve? | CNAME records of `opslab.internal` in each account | `./day07/ladder.sh dns` |
| Forward and return routes? | route, state and target per table; `MISSING`, `DEAD` (not active) or `STALE` (not the current connection), exit 3 | `./day07/ladder.sh routes` |
| Which source does each rule admit? | ingress rules of the ALB SG (A) and the partner NLB SG (B), and the network ACL entries of the subnets (both directions, with ports) | `./day07/ladder.sh sg`, `refs` |
| Does the app get through, each way? | `upstream_status`, `elapsed_ms`, error text | `./probe.sh a partner`, `./probe.sh b team` |
| Why is a path blocked? | Reachability Analyzer explanation code | console or CLI as account A (stretch) |
| What does it cost? | hourly and per-GB arithmetic | `./day07/cost.sh 1 1` |

## Lab

Full text, expected output and fixes: [`labs/day07/README.md`](../labs/day07/README.md). Answers: [`labs/day07/SOLUTION.md`](../labs/day07/SOLUTION.md). Run everything from `aws_devops_sre/operator/labs`. Terraform runs only through `./up.sh` and `./tf.sh`.

### Step 1 - bring the stack up (8 min)

```sh
cd aws_devops_sre/operator/labs
./doctor.sh
./up.sh day7
```

`up.sh` prints the target state: base (with B's VPCs), service with `alb_internal=true`, `ingress_mode=vpc_origin`, `cert_arn=` empty, the partner service and NLB in B, edge on `origin_mode=none`, and xacct with nothing on. It asks before each apply. From a torn-down start `up.sh` builds base, service and the edge on `none` in that order (nothing from Day 6 is assumed). Read each plan and predict replacements.
Then open the probe port to your own address (the app is called from your laptop, never from the internet). The `-var` is forgotten on the next plain `tf.sh` call, so a later `./up.sh day7` closes it again; pass it again when you need it:

```sh
./tf.sh service apply -var enable_probe=true
```

### Step 2 - the baseline: nothing is connected (6 min)

```sh
./day07/ladder.sh outputs
./probe.sh a partner
./probe.sh b team
```

Write what each call prints and which rung it points to. No toggle is on, so no friendly name has a record yet.

### Step 3 - peering, both directions (14 min)

```sh
./tf.sh xacct apply -var enable_peering=true
./day07/ladder.sh conn
./day07/ladder.sh az
./day07/ladder.sh dns
./day07/ladder.sh routes
./day07/ladder.sh sg
./probe.sh a partner
./probe.sh b team
```

Read the plan first: resources in both accounts, one accept step in B, routes in four tables, rules, two private zones. Climb the ladder in order and write one line per rung. Both probes should answer with `upstream_status` 200.

### Step 4 - security-group references over peering (8 min)

```sh
./tf.sh xacct apply -var enable_peering=true -var sg_mode=reference
./day07/ladder.sh refs
./probe.sh a partner
./probe.sh b team
```

The plan replaces two rules (a rule cannot change between a CIDR and a group reference in place). Whether the reference admits traffic in a live account is an open item (check): record what `refs` and the probes show. If it fails, go back with `-var sg_mode=cidr`.

### Step 5 - swap to Transit Gateway (14 min)

```sh
./tf.sh xacct apply -var enable_tgw=true
./day07/ladder.sh conn
./day07/ladder.sh routes
./probe.sh a partner
./probe.sh b team
./day07/cost.sh 1 1
```

The plan destroys the peering and builds the gateway, the RAM share, two attachments, an explicit route table and the routes: both directions are down until the attachment is `available`. `conn` shows the invitation B accepted and the attachment states. Write which rung each state belongs to.
Optional, outside the budget (about 5 min): `-var enable_tgw=true -var sg_mode=reference` is the experiment; record what `ladder.sh sg` and the probes show.

### Step 6 - fill in the ladder card (10 min)

Write one line per rung (identity, sharing, DNS, route, return route, SG/NACL, TLS, application): the command, the healthy output you saw, and the unhealthy output you would expect. Then do exercises 1 to 4 (19 min in all, budgeted in the table above).

### Step 7 - blind fault (25 min, no AI)

```sh
./fault.sh random --days 7-7
```

One change was made. Keep a connection on (peering or Transit Gateway) so a drill can fire. Diagnose from the ladder and your own commands; the tool tells you how to keep steady traffic running. Write the first clue, then `./fault.sh restore` and `./fault.sh reveal`.

## Exercises

### Exercise 1 — Name the rung

Five outputs, each from a different failure: (a) `./probe.sh a partner` returns 502 after 12 ms with "no such host"; (b) the wrappers refuse with "profile ... is account X but lab.env says ..."; (c) `ladder.sh conn` prints `pending-acceptance`; (d) a call to an HTTPS name fails with a certificate-name mismatch; (e) the probe returns 200 but `upstream_status` is 503. Name the rung for each and the next command.

**Hint:** read the ladder table top to bottom. Fast errors are of two kinds: "no such host" means no address was found (rung 3); "connection refused" means the host answered and nothing listens (rung 8). A silent 5-second wait means no answer came back at all.

**Solution sketch:** (a) rung 3, DNS: `ladder.sh dns`, is the zone and record there for the active toggle? (b) rung 1, identity: fix the profile or `lab.env` before anything else. (c) rung 2: B accepts the request (Terraform's accepter does it; by hand `aws ec2 accept-vpc-peering-connection` in B). (d) rung 7, TLS: compare the certificate's names with the name called (`openssl s_client`, not used in today's lab). (e) rung 8: a connection was made, so look at target health and the app.

### Exercise 2 — Overlap, on paper

Account B holds a VPC with `10.60.0.0/16`, the same as A. (a) What state does a peering request report, and who sees it? (b) What does a Transit Gateway do with the attachment's range? (c) Name three ways to reach a service in that VPC without re-addressing, and say which two Day 8 builds.

**Hint:** peering says no loudly, Transit Gateway says nothing unless NAT rules exist; the pages are linked in the concepts.

**Solution sketch:** (a) `failed`; it stays visible to the requester for 2 hours and cannot be accepted, rejected or deleted ([lifecycle](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html)). (b) Without NAT rules the range is not propagated: no error, missing routes ([page](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)). (c) PrivateLink and a VPC Lattice resource endpoint put ENIs in the consumer VPC, so there is no IP conflict (Day 8 builds both). Transit Gateway 1:1 NAT rules on both attachments make a routed design work, at the price of a hub, two attachments, a NAT add-on (rate: check) and rules to keep for every range. Re-addressing also works but is out of scope here.

### Exercise 3 — Peering or Transit Gateway: a one-paragraph decision

For each: (a) A and B, two VPCs, both ways, no overlap, one hour a day; (b) A, B and four other accounts, shared services, central route control; (c) A needs one partner API in B, one way, B's range overlaps A's. Choose one option each, name the axis that decided it, and run `./day07/cost.sh 8 5` to put a number on (a).

**Hint:** the axes are direction, overlap, protocol, ownership, scale and cost; the SRA threshold is ten VPCs.

**Solution sketch:** (a) peering: two controlled VPCs, simplest; the table shows a Transit Gateway at 8 h costing 8 x $0.14 + 5 x $0.02 = $1.22 while peering has no hourly charge (AWS: no charge to create; cross-AZ transfer: check). (b) Transit Gateway: scale and ownership of routes. (c) not peering and not a plain Transit Gateway (overlap); PrivateLink or Lattice (Day 8). A Transit Gateway with 1:1 NAT could route it but adds a hub, two attachments and a NAT add-on for one API, so it is rejected on cost and complexity.

### Exercise 4 — The outdated whitepaper

The multi-VPC whitepaper table says "Security group cross-referencing: Transit Gateway: Not supported" ([page](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-vpc-solution.html), undated in the tool). The Transit Gateway user guide and a launch blog say it is supported in inbound rules. (a) Which do you trust, and why? (b) What would you check live before relying on it for a cross-account design? (c) Which flags and which rule direction?

**Hint:** prefer the page that states conditions and exclusions; then prove it in your own account.

**Solution sketch:** (a) the user guide, which names the conditions (both flags, inbound only, same Region, listed exclusions) and the blog; treat the whitepaper row as stale, but say so in the record. (b) With `sg_mode=reference`, `describe-security-group-references` and a two-way probe, plus Reachability Analyzer codes `SG_REFERENCING_SUPPORT` and `SG_REFERENCES_NOT_PRESERVED` ([codes](https://docs.aws.amazon.com/vpc/latest/reachability/explanation-codes.html)). (c) enabled on the gateway and on each attachment; inbound rules only.

## Anti-patterns

- **A route on one side only.** The first packet can arrive but the answer has no way back, so the connection never completes; the symptom is a timeout on the caller and an empty log on the callee.
- **Opening a security group to `0.0.0.0/0` to "see if it is the group".** Name the peer range or group.
- **Accepting a peering request or an invitation from an account you do not recognise.** Acceptance is the consent step.
- **Attaching to a Transit Gateway and expecting routes.** Attaching adds none.
- **Overlapping ranges "for now".** Peering fails; the gateway drops them without a word unless you add NAT rules on both sides.
- **Leaving the connection up overnight.** The Transit Gateway bills two attachment-hours every hour.
- **Changing two rungs at once while debugging.** One change, then the same test.
- **Reading the console instead of the evidence.** Paste the output next to your claim.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe/get/list calls:

```sh
aws ec2 describe-vpc-peering-connections --query 'VpcPeeringConnections[].[VpcPeeringConnectionId,Status.Code,RequesterVpcInfo.CidrBlock,AccepterVpcInfo.CidrBlock]' --profile WORK_PROFILE
aws ec2 describe-transit-gateway-attachments --query 'TransitGatewayAttachments[].[TransitGatewayAttachmentId,ResourceType,ResourceOwnerId,State]' --profile WORK_PROFILE
aws ram get-resource-shares --resource-owner SELF --profile WORK_PROFILE
aws ec2 describe-route-tables --query 'RouteTables[].Routes[?VpcPeeringConnectionId!=`null`].[DestinationCidrBlock,VpcPeeringConnectionId]' --profile WORK_PROFILE
aws ec2 describe-security-group-references --group-id SG_ID --profile WORK_PROFILE
```

Questions: which peering connections have a route in only one account's tables? Which resources are shared outside your organization? Do any attached VPCs overlap? Do not add the company account to `lab.env`.

## With / without AI

- **Without AI:** the predictions, the ladder card, the first 20 minutes of the blind fault, exercise 1.
- **With AI, after your own attempt:** ask for a review of your decision paragraph, or for the meaning of a Reachability Analyzer explanation code via the AWS Knowledge MCP server ([`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)). Check any value an assistant gives you against the AWS page it names.

## Done when

- [ ] `./up.sh day7` finished and you can name every plan item you read, including the one accept step in B.
- [ ] Peering was `active`, `ladder.sh routes` was clean, and both probes returned `upstream_status` 200.
- [ ] You recorded what `sg_mode=reference` did over peering (`refs` output and both probes), or why you went back.
- [ ] You swapped to Transit Gateway, saw the invitation and attachment states in `ladder.sh conn`, and got 200 both ways.
- [ ] The ladder card has a command and a healthy and unhealthy output for all eight rungs.
- [ ] Exercises 1 to 4 are written, including the cost number from `cost.sh`.
- [ ] You solved the blind fault, named the first clue, and `./fault.sh restore` ran.
- [ ] Day 7 predictions are compared with reality (one sentence on the largest miss).

## Spaced review

15 minutes, from memory, before the new material. Answers are in [`RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) (Days 4 to 6); open them only after you wrote yours.

1. **Day 5:** why do you set a managed WAF rule to Count before Block, and what do you still get from it?
2. **Day 6:** the three steps of the move to a VPC origin, in order, and why the edge goes first.
3. **Day 4:** which two conditions let ACM renew a certificate by itself?
4. **Link to today:** the Day 6 move made the ALB internal. Which of today's toggles would have failed on a public ALB, and what does the guard tell you? (Answer: [`SOLUTION.md`](../labs/day07/SOLUTION.md), "Spaced review, item 4".)

## Teardown

Part of the last 20 minutes (start `./down.sh` first; the confirmations need you, the waits do not). `./fault.sh restore` if a fault is active, then `./down.sh` (order: xacct, then edge to none, then service; account B is destroyed while `ENABLE_ACCOUNT_B` is still true), then `./verify-teardown.sh --allow-edge`. With account B on, a clean run ends with a line starting `CLEAN:`.
Steps, the cost of leaving things up, and what to do if B shows leftovers: [`labs/day07/teardown.md`](../labs/day07/teardown.md). Next: [Day 8](day08.md).
