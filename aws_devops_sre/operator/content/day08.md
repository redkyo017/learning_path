# Day 8 — Cross-account II: service-level connections and Checkpoint 2

Time: 180 minutes (limit 180). Order: start lab step 1 (`./up.sh day8` builds everything from a torn-down start, because every day ends with `down.sh`; the apply prompts need you, the waits do not), do the spaced review (15) while it applies, read the concepts, then steps 2 to 4, the exercises, teardown, and the checkpoint last. The build (ALB, ECS service, B's partner service, NLB) is not measured: the table assumes it finishes within the 50 minutes of review and reading; if it does not, the overrun is yours to add, so stop and write down the time.

| Block | Min |
|---|---|
| Spaced review (while step 1 applies) | 15 |
| Concepts (this file) | 35 |
| Lab steps 1 to 4 (6 + 4 + 4 + 14 + 14, including the probe apply in step 1) | 42 |
| Exercises 1 to 4 (14 + 5 + 5 + 5) | 29 |
| Apply waits that reading does not cover | 4 |
| Teardown (`down.sh` and `verify-teardown.sh`; the destroy time is unmeasured, so write down any overrun; the checkpoint needs no terminal) | 15 |
| [Checkpoint 2](checkpoint2.md): no notes, no AI, no code open | 40 |

The checkpoint replaces today's blind fault and self-check. You need account B (`ENABLE_ACCOUNT_B=true`), and the image from Day 2. Nothing from Day 7 is assumed to be up; the day table gives the HTTP:80 ALB. The Lattice **service** path is a stretch outside the 180 minutes (step 5, by hand); nothing in the table depends on it.

## Why this matters

Routing two networks together is more than most cross-account calls need. A team calls one partner API; the partner calls one webhook back. Giving each side a route to the whole other network widens what can break and what can be reached. PrivateLink and VPC Lattice expose **one service** and need no route between the ranges, which also makes overlapping ranges a non-issue.
At work this is the answer to "can they reach our service without seeing our network?", and the reason a team that owns the load balancer gets to decide who may connect. Today you build both PrivateLink directions, expose a service in a range that overlaps yours, write a decision record that defends the choice on six axes, and then defend it again without notes.

Cost: interface endpoints are $0.013 per AZ-hour plus $0.01 per GB; a resource endpoint is $0.026 per hour; an NLB is $0.0252 per hour (README price table, AWS public price list published 2026-11-18 to 25). Each PrivateLink direction needs an endpoint (2 zones) in the consumer and an NLB in the provider, so each direction is $0.0512 an hour and both together about $0.1024 an hour: `./day07/cost.sh 3 5` does the sums. A peering connection, by contrast, has "no charge to create" and free same-AZ transfer ([page](https://docs.aws.amazon.com/vpc/latest/peering/what-is-vpc-peering.html)): PrivateLink is chosen for what it exposes, not for being cheaper. Hourly billing for an endpoint stops when you delete it, and a partial hour counts as a full hour ([pricing](https://aws.amazon.com/privatelink/pricing/), read 2026-11-29).

## Predict first

Write these in a scratch file before you run anything. Answers: [`SOLUTION.md`](../labs/day08/SOLUTION.md), section "Predictions".

1. A calls a service in B (A to B) and B calls one in A (B to A). How many endpoint services exist, and which account owns each?
2. The provider requires acceptance and has not accepted. What state does the consumer's endpoint show (API spelling), and what do its calls do?
3. A's subnet is in zone name `ap-southeast-1a`. B's service is enabled in a subnet also named `ap-southeast-1a`. Can you tell from the names that they share a zone? What do you compare instead?
4. The partner app receives a request that came through an endpoint and an NLB. Is the source address A's client, or something else?
5. An NLB has a listener in front of an ALB. Which listener protocol can it use, and which health-check protocols can the target group use?
6. B's overlap VPC has the same range as A. A reaches a TCP service there through a Lattice resource endpoint. By what name does the app call it, and where does that name come from?
7. B shares the Lattice resource configuration with A through RAM and A does nothing for a day. What has happened to the offer?

## Core concepts

### PrivateLink: one provider, one consumer, one direction

- The **provider** puts a Network Load Balancer in front of its service and creates an endpoint service on it. The **consumer** creates an interface endpoint to the service name; the endpoint is a set of ENIs in the consumer's subnets, so the consumer's range never meets the provider's ([concepts](https://docs.aws.amazon.com/vpc/latest/privatelink/concepts.html)). The SRA describes PrivateLink as unidirectional ([SRA](https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html)); that two directions therefore need two endpoint services, one per provider, is this course's inference from that.
- **Principals:** a service has no permissions by default; you allow `arn:aws:iam::<account>:root` (or a role). Never `*`: with "everyone allowed" plus auto-accept the load balancer is effectively public ([page](https://docs.aws.amazon.com/vpc/latest/privatelink/configure-endpoint-service.html)). Removing a permission does not affect connections already accepted (same page).
- **Acceptance:** with acceptance required, a connection stays pending until the provider accepts it. The CLI page's example prints `pendingAcceptance`, while its Output section lists the values in PascalCase ([CLI page](https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-vpc-endpoint-connections.html)); this course does not rely on one spelling and the helper prints what the call returns. The console says "Pending acceptance", "Available", "Rejected". Pending and rejected endpoints make calls time out ([knowledge centre](https://repost.aws/knowledge-center/connect-endpoint-service-vpc)). Both services in this layer require acceptance and accept in Terraform. No window for acceptance was found (check).
- **AZs:** the consumer can create endpoints only in zones where the service is enabled. Zone **names** map to different physical zones per account; compare zone **IDs** (`apse1-az1`). The error for a mismatch is "The VPC endpoint service ... does not support the Availability Zone of the subnet" ([create endpoint service](https://docs.aws.amazon.com/vpc/latest/privatelink/create-endpoint-service.html), [knowledge centre](https://repost.aws/knowledge-center/interface-endpoint-availability-zone), [RAM AZ IDs](https://docs.aws.amazon.com/ram/latest/userguide/working-with-az-ids.html)). Enable at least two zones ([page](https://docs.aws.amazon.com/vpc/latest/privatelink/privatelink-share-your-services.html)). One matched zone means all traffic crosses one endpoint, which is not highly available ([anti-patterns](https://docs.aws.amazon.com/prescriptive-guidance/latest/saas-network-access-options/anti-patterns.html)).
- **Source address:** the provider's app sees the NLB node's private address, not the client's, unless proxy protocol v2 is on ([page](https://docs.aws.amazon.com/vpc/latest/privatelink/create-endpoint-service.html)). The NLB setting "enforce inbound rules on PrivateLink traffic" (default on) changes only what the NLB's own security group evaluates: with it on, the rules see the client's private address instead of the endpoint interface ([page](https://repost.aws/knowledge-center/security-network-acl-vpc-endpoint)); with it off the rules are not applied to PrivateLink traffic ([page](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html)). It does not change what the app sees. This layer writes one CIDR rule on the NLB group for the consumer's range.
- **Names:** the endpoint has a regional DNS name and zonal names; the layer does not use private DNS: each private zone `opslab.internal` holds a CNAME (`partner` or `team`) to the endpoint's name.
- **Security groups:** the endpoint needs its own group (inbound from your clients) and inherits the subnet's network ACL. Today's rules use CIDR ranges, so `sg_mode` has no effect: the provider's group faces the NLB's or the consumer's addresses, not a group of the consumer's account (the knowledge-centre page above describes the rule source as the client's private IP address; whether any reference form works across PrivateLink is not settled on the pages read: check).

### An ALB behind an NLB (B to A)

- A target group of type `alb` lets the NLB forward to an ALB. The NLB listener must be **TCP** (not TLS), the group's port must equal an ALB listener port, one ALB per target group, same VPC and account, IPv4 only ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/application-load-balancer-type-target-group-for-network-load-balancer/); [NLB page](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/application-load-balancer-target.html)). An ALB cannot be deleted while it is registered.
- Health checks for an `alb` target group use HTTP or HTTPS, so set the protocol explicitly ([health checks](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/target-group-health-checks.html)). **Conflict:** the blog says the health-check settings cannot be edited; the AWS pages describe configurable HTTP and HTTPS checks and only the group's attributes are fixed. This course follows the pages and treats the blog as stale until a live run says otherwise (exercise 3).
- The ALB's security group admits the **NLB's group** on the target port and the health-check port. An NLB created without a security group cannot get one later, so it gets one from the start ([NLB security groups](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html)).

### VPC Lattice resources (A to the overlap VPC in B)

- A **resource gateway** is a set of ENIs in the provider VPC; a **resource configuration** names the target (IP, domain name, CIDR or an RDS ARN); the consumer creates a **resource endpoint** and calls the endpoint's DNS name ([resource gateway](https://docs.aws.amazon.com/vpc-lattice/latest/ug/resource-gateway.html), [resource configuration](https://docs.aws.amazon.com/vpc-lattice/latest/ug/resource-configuration.html)). Overlapping ranges are the case it was designed for ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/vpc-resource-gateways-implementation-patterns-and-use-cases/)).
- The gateway's security groups control **outbound** traffic to the resource: add an outbound rule for its port. TCP is the default and, for domain and IP targets, the only protocol (`TCP_UDP` is for CIDR types).
- **Zones:** at least one zone of the consumer's endpoint and the gateway must overlap. The layer needs a shared zone ID (a precondition checks).
- **DNS mode** (`PUBLIC` or `IN_VPC`) on the gateway: decide it once. The user guide says you can change it after creation, that the change applies to all resource configurations on the gateway, and that it is applied asynchronously ([resource gateway](https://docs.aws.amazon.com/vpc-lattice/latest/ug/resource-gateway.html), [update](https://docs.aws.amazon.com/vpc-lattice/latest/ug/update-resource-gateway.html): change it in a separate request; status `UPDATE_IN_PROGRESS`, then `ACTIVE`). Whether provider 6.74.0 updates it in place or replaces the gateway: check; this course never changes it.
- **Sharing:** the resource configuration is shared with RAM to A. Without Organizations A gets an invitation. Lattice types are not on RAM's 7-day list, so by that page's rule the invitation lasts **12 hours**, after which the share must be recreated ([page](https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html)).
- The API takes a domain name in `dnsResource` ([create_resource_configuration](https://docs.aws.amazon.com/boto3/latest/reference/services/vpc-lattice/client/create_resource_configuration.html); its [CLI page](https://docs.aws.amazon.com/vpc-lattice/latest/ug/create-resource-configuration.html) shows `dnsResource={domainName=my-alb-...}` for a load balancer name). The pages read do not say that an **internal** NLB's `*.elb.amazonaws.com` name works, so today's lab is the proof.
- The layer creates the overlap workload in B (task, NLB, SGs), the gateway, the configuration, the share and the endpoint in A. Nothing connects the two ranges: `ladder.sh routes` is meaningless here.

### VPC Lattice service (the stretch)

A **service** has listeners, rules and a target group; services and service networks are shared with RAM; Lattice uses link-local `169.254.0.0/16` space so overlapping IPv4 VPCs can talk, and security groups use the managed prefix list `com.amazonaws.ap-southeast-1.vpc-lattice` ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/build-secure-multi-account-multi-vpc-connectivity-for-your-applications-with-amazon-vpc-lattice/), [security groups](https://docs.aws.amazon.com/vpc-lattice/latest/ug/security-groups.html)). Auth policies apply to services, not to resource configurations. The layer does not build it (`enable_lattice_service` fails on purpose): step 5 builds it by hand.

### The decision matrix

| Axis | Peering | Transit Gateway | PrivateLink | Lattice resource / service |
|---|---|---|---|---|
| Direction | both ways | both ways | one way per service | resource: one way; service: any |
| Overlapping range | refused | not propagated; routable only with 1:1 NAT rules on both attachments (paid add-on) | works | works |
| Protocol | any IP | any IP | TCP through an NLB | TCP (resource); HTTP, gRPC (service) |
| Ownership | each edits its routes | owner controls route tables | provider controls who connects | provider shares; consumer endpoint |
| Scale | 50 per VPC (to 125) | 5,000 attachments per transit gateway | 50 interface endpoints per VPC (adjustable) | 500 service associations per service network (quota page) |
| Cost here | no charge to create; same-AZ transfer free; cross-AZ per-GB: check | $0.14 per hour (two attachments) + $0.02/GB | $0.0512 per hour per direction (endpoint 2 x $0.013 + provider NLB $0.0252) + $0.01/GB | resource: endpoint $0.026 + NLB + task, gateway rate: check; service $0.0325/h |

Sources: [security reference architecture](https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html), the [whitepaper table](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-vpc-solution.html) (its Transit Gateway security-group row is stale: Day 7 exercise 4), [endpoint quotas](https://docs.aws.amazon.com/vpc/latest/privatelink/vpc-limits-endpoints.html), [Lattice quotas](https://docs.aws.amazon.com/vpc-lattice/latest/ug/quotas.html) ("Service associations per service network: 500"). Prices: README price table; the Lattice resource-gateway hourly rate, the endpoint-service rate and the 1:1 NAT add-on rate are not in it (check).

**Transit Gateway 1:1 NAT (re-read 2026-11-29).** AWS announced it in October 2026: "connect private networks with overlapping IP address ranges without the need for renumbering, deploying a NAT appliance, or writing return-traffic rules" ([what's new](https://aws.amazon.com/about-aws/whats-new/2026/10/aws-transit-gateway-cloud-wan-1-1-nat/)). The [guide](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat.html) describes static, stateless translation of IPv4 addresses per attachment, with equal prefix lengths and host bits kept. With identical ranges both attachments need a rule ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-11-nat-on-aws-transit-gateway-and-aws-cloud-wan/)). The [pricing page](https://aws.amazon.com/transit-gateway/pricing/) says it is "a paid add-on feature, billed at standard Regional NAT Gateway hourly and data processing rates", on top of the attachment hours. So "overlap rules out routed options" is no longer true; this course rejects the option for a **one-service** need on cost and complexity (hub, attachments, NAT add-on, rules to keep), and builds PrivateLink and Lattice instead. Whether it works for an attachment shared across accounts: check.

## AWS guidance

### Recommendations

1. **Use PrivateLink for one-way access to one service, or when ranges overlap**; two directions need two endpoint services (the SRA calls PrivateLink unidirectional; the count is an inference) ([SRA](https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html)).
2. **Front the ALB with an internal NLB (ALB-type target group, TCP listener), then publish the NLB as the endpoint service** ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/application-load-balancer-type-target-group-for-network-load-balancer/)).
3. **Allow the consumer's account (or a role), never `*`, and accept each request** ([configure endpoint service](https://docs.aws.amazon.com/vpc/latest/privatelink/configure-endpoint-service.html)).
4. **Enable the service in at least two zones and match consumer subnets by zone ID** ([share your services](https://docs.aws.amazon.com/vpc/latest/privatelink/privatelink-share-your-services.html)).
5. **Use a Lattice resource configuration when the target is a private IP or name and ranges overlap**; decide the DNS mode first and set `allow_association_to_shareable_service_network` to false to stop transitive sharing ([resource configuration](https://docs.aws.amazon.com/vpc-lattice/latest/ug/resource-configuration.html)).
6. **Tear down consumers first, then the share, the configuration and the gateway; deregister the ALB from the NLB before deleting the ALB** ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/use-private-domain-name-targets-with-amazon-vpc-lattice/)).

### Use cases

- **Team app calls a partner API behind an ALB; the partner must not see your network:** an NLB with an ALB-type target group plus an endpoint service in the partner account, an interface endpoint in yours ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/application-load-balancer-type-target-group-for-network-load-balancer/)). That is A to B today.
- **The partner calls back into your app (a webhook):** a second endpoint service in your account, an endpoint in theirs (same blog). That is B to A today.
- **A partner VPC reuses your range and exposes a plain TCP service:** a Lattice resource configuration and resource endpoint ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/vpc-resource-gateways-implementation-patterns-and-use-cases/)). That is the overlap VPC today.
- **Cross-account database access:** PrivateLink with an NLB in front of the database proxy ([blog](https://aws.amazon.com/blogs/database/access-amazon-rds-across-aws-accounts-using-aws-privatelink-network-load-balancer-and-amazon-rds-proxy/)).

### Practice

- [ALB as an NLB target, with PrivateLink](https://aws.amazon.com/blogs/networking-and-content-delivery/application-load-balancer-type-target-group-for-network-load-balancer/): the whole B-to-A path of step 3.
- [Resource gateway patterns](https://aws.amazon.com/blogs/networking-and-content-delivery/vpc-resource-gateways-implementation-patterns-and-use-cases/): the overlapping-range pattern is step 4.
- [Endpoint service connection troubleshooting](https://repost.aws/knowledge-center/connect-endpoint-service-vpc): principal, acceptance, zones, groups; exercise 2.
- [Private domain-name targets with Lattice](https://aws.amazon.com/blogs/networking-and-content-delivery/use-private-domain-name-targets-with-amazon-vpc-lattice/): the stretch, in its page order.
- A workshop for PrivateLink and Lattice: the search found no page (check).

## Evidence map

| Hop or question | Evidence | Command (read-only) |
|---|---|---|
| Same zones in both accounts? | zone name and zone ID per account | `./day08/pl-probe.sh azids` |
| Is the service up, who may connect, in which zones? | service state, acceptance flag, zone names, allowed principals | `./day08/pl-probe.sh services` |
| Did the provider accept? | connection state `pendingAcceptance`, `available`, `rejected` (console: Pending acceptance, Available, Rejected) | `./day08/pl-probe.sh conns` |
| Is the endpoint available, in which subnets? | state, type (Interface, Resource), service name | `./day08/pl-probe.sh endpoints` |
| Does the NLB see a healthy ALB? | target health and reason | `./day08/pl-probe.sh nlb` |
| Lattice objects and the invitation | gateways, configurations, RAM status | `./day08/pl-probe.sh lattice` |
| Names and URLs in the layer | friendly URLs | `./day07/ladder.sh outputs`, `ladder.sh dns` |
| Does the app get through each way? | `upstream_status`, `elapsed_ms` | `./probe.sh a partner`, `./probe.sh b team`, `./probe.sh a overlap` |
| What does it cost? | hourly and per-GB sums | `./day07/cost.sh 3 5` |

## Lab

Full text, expected output and fixes: [`labs/day08/README.md`](../labs/day08/README.md). Answers: [`labs/day08/SOLUTION.md`](../labs/day08/SOLUTION.md). Run everything from `aws_devops_sre/operator/labs`. Terraform runs only through `./up.sh` and `./tf.sh`.

### Step 1 - build the stack and open the probe port (6 + 4 min, start first)

```sh
cd aws_devops_sre/operator/labs
./doctor.sh
./up.sh day8
```

The day table passes no toggle to xacct, so xacct has nothing to build yet; read each plan and predict replacements. When it ends, open the probe port to your own address (forgotten on the next plain `tf.sh` call):

```sh
./tf.sh service apply -var enable_probe=true
```

### Step 2 - zone IDs first (4 min)

```sh
./day08/pl-probe.sh azids
./day07/ladder.sh az
```

Write which zone name is which zone ID in A and in B. Every PrivateLink and Lattice apply later depends on a shared ID.

### Step 3 - PrivateLink, both directions (14 min)

Steps 3 and 4 each include applies that create an NLB, endpoints, ECS tasks or Lattice objects; "4 minutes of apply waits" in the table is optimistic. Read the next step while an apply runs, and write any overrun down instead of cutting the checks.

```sh
./tf.sh xacct apply -var enable_privatelink=true
./day08/pl-probe.sh services
./day08/pl-probe.sh conns
./day08/pl-probe.sh endpoints
./day08/pl-probe.sh nlb
./day07/ladder.sh outputs
./probe.sh a partner
./probe.sh b team
./day07/ladder.sh routes
```

Read the plan: two endpoint services, two endpoints, two accepters, an NLB with an ALB-type target group in A, rules, private-zone records. Then write: states of both connections, target health, both probe answers. The last command should report `MISSING` and exit 3: there is **no route** in either direction and the traffic works anyway. Say why.

### Step 4 - Lattice resource to the overlapping VPC (14 min)

```sh
./tf.sh xacct apply -var enable_lattice_resource=true
./day08/pl-probe.sh lattice
./day08/pl-probe.sh endpoints
./probe.sh a overlap
```

Only one connection type may be on at a time, so this apply destroys PrivateLink and builds the Lattice objects. Record: the type shown for the endpoint, the invitation status, the answer from `probe.sh a overlap` and its `elapsed_ms`. Open items to record, not to assume: whether the internal NLB name was accepted as a target, whether the RAM share and the `Resource` endpoint type worked through Terraform, and the gateway's DNS mode. If the probe times out, climb the same ladder: invitation, zone IDs, gateway outbound rule, NLB targets in B.

### Step 5 - Lattice service by hand (stretch, about 30 to 40 minutes, outside the 180)

Outline in [`labs/day08/README.md`](../labs/day08/README.md): service network, service, listener, target group, VPC association, the Lattice prefix list in the groups, a RAM share and an accept. Not tested; several parts are marked "check" in the README outline. Remove everything you built by hand before `down.sh`, in reverse order.

## Exercises

### Exercise 1 — Write the decision record

Using the template below, write one record for each of three needs: (a) A's app calls B's partner API, one way, ranges do not overlap, one team on each side, a few requests a minute; (b) the partner calls back into A, same constraints; (c) A needs one TCP service in B's overlap VPC. Choose from peering, Transit Gateway (with 1:1 NAT when ranges overlap), PrivateLink, Lattice resource. Use `./day07/cost.sh 730 20` for the one-month cost column.

```text
Title:
Status: proposed / accepted / superseded by ...
Context: who calls whom, direction, protocol, ranges (overlap?), owners, scale, date
Options considered: one line each, with its cost per hour and per GB (source and date)
Decision: one sentence
Axes: direction | overlap | protocol | ownership | scale | cost
Consequences: what we get, what we give up, what we monitor
Revisit when: a measurable trigger
```

**Hint:** write the axes row first: if the answer for overlap or direction already rules out two options, say that before you compare cost. Count every component on each side (endpoint, NLB, attachments), not only the one that is new.

**Solution sketch:** (a) PrivateLink A to B: one service, no route, provider controls who connects. It is not the cheapest: peering has no hourly charge, so PrivateLink wins here on exposure and ownership (a route to the whole range versus one service), which the record must say. (b) a second PrivateLink in the other direction: one service per provider. (c) a Lattice resource endpoint, or PrivateLink with an NLB: overlap rules out peering and a plain Transit Gateway; a Transit Gateway with 1:1 NAT would work but adds a hub, two attachments and a paid NAT add-on for one service, so it is rejected on cost and complexity. The cost column from `cost.sh` is in the SOLUTION; mark any rate that says `check` as unknown.

### Exercise 2 — Zones and acceptance

(a) A consumer endpoint fails with "does not support the Availability Zone of the subnet". Give your first two checks. (b) The endpoint is created but `curl` hangs. Name the state you look at, in which account, and what fixes it. (c) A and B both have a subnet named `ap-southeast-1b`. Why is that not enough?

**Hint:** the provider owns the zone list and the acceptance; the consumer owns only its subnets.

**Solution sketch:** (a) the provider's zones from `pl-probe.sh services` (names) and both accounts' zone IDs from `azids`, then choose consumer subnets whose ID is in the provider's list, or enable the zone on the NLB ([page](https://repost.aws/knowledge-center/interface-endpoint-availability-zone)). (b) the endpoint's state in A and the connection's state in B (`conns`): `pendingAcceptance` or `rejected`; the provider accepts. (c) names map to different zones per account; compare IDs.

### Exercise 3 — The NLB cannot see the ALB

The NLB in A reports the ALB target `unhealthy`. List your four checks in order, and say what you do about the blog-versus-page conflict on health-check settings.

**Hint:** the target group points at a listener port; the ALB's group must admit the NLB's group.

**Solution sketch:** (1) the group's port equals an ALB listener port and the NLB listener is TCP; (2) health-check protocol HTTP or HTTPS with a path that answers (`/readyz`); (3) the ALB's group admits the NLB's group on the target and health-check ports; (4) limits: same VPC and account, IPv4 only, one ALB per group. `pl-probe.sh nlb` gives the reason code. Conflict: try the explicit HTTP setting the layer uses; if the console or API refuses edits, record that the blog was right and say which page to correct.

### Exercise 4 — What does it cost if I forget it?

Run `./day07/cost.sh 730 100`. (a) Which options pass the $15 course cap in one month, and by how much for PrivateLink both ways? (b) Which sums are incomplete, and why? (c) How many hours of PrivateLink both ways fit in $15 (hours only)?

**Hint:** divide $15 by the hourly figure; a `+` after a total means a rate is missing.

**Solution sketch:** (a) every row that prints a hourly cost above zero passes $15 within a month; PrivateLink both ways is $75.75 (0.1024 x 730 + 100 x 0.01), $60.75 over. (b) peering (cross-AZ per-GB rate: check), the Lattice rows and the NAT row: rates missing, shown with `+`. (c) 15 / 0.1024 is about 146 hours; the real limit also holds the other days' spending, so use the budget alarms.

## Anti-patterns

- **Allowing `*` as the principal "to test".** With auto-accept the service is effectively public.
- **Picking zones by name.** Compare zone IDs.
- **A TLS listener on the NLB in front of an ALB.** Use TCP.
- **Reading the blog as the last word on health checks.** The pages and a live run decide.
- **Routing two ranges together "so PrivateLink is not needed".** With overlapping ranges peering fails and a Transit Gateway needs a paid 1:1 NAT add-on on both attachments; with distinct ranges it opens a route to the whole network for one service.
- **Leaving an endpoint after the service is gone.** Hourly billing runs until you delete it.
- **Sharing a Lattice configuration and answering the invitation tomorrow.** It lasts 12 hours.
- **Choosing by habit.** Write the axes first.
- **Starting the checkpoint with notes open.** It measures your search, not your recall.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe/get/list calls:

```sh
aws ec2 describe-vpc-endpoint-service-configurations --query 'ServiceConfigurations[].[ServiceId,ServiceName,AcceptanceRequired,AvailabilityZones]' --profile WORK_PROFILE
aws ec2 describe-vpc-endpoint-service-permissions --service-id SERVICE_ID --query 'AllowedPrincipals[].Principal' --profile WORK_PROFILE
aws ec2 describe-vpc-endpoint-connections --query 'VpcEndpointConnections[].[ServiceId,VpcEndpointId,VpcEndpointOwner,VpcEndpointState]' --profile WORK_PROFILE
aws ec2 describe-vpc-endpoints --query 'VpcEndpoints[].[VpcEndpointId,VpcEndpointType,State,ServiceName]' --profile WORK_PROFILE
aws vpc-lattice list-resource-gateways --profile WORK_PROFILE
aws elbv2 describe-target-groups --query "TargetGroups[?TargetType=='alb'].[TargetGroupName,Port,HealthCheckProtocol]" --profile WORK_PROFILE
```

Questions: does any endpoint service allow `*`? Do any connections sit in pendingAcceptance? Which endpoints belong to services nobody owns any more? Do not add the company account to `lab.env`.

## With / without AI

- **Without AI:** the predictions, the axes row of each decision record, and the whole checkpoint.
- **With AI, after your own attempt:** ask for a review of your records, or for a check of a limit against the AWS page it names via the AWS Knowledge MCP server ([`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)). Check any value an assistant gives you against that page.

## Done when

- [ ] `./up.sh day8` finished, you read each plan, and the probe setting is on.
- [ ] You wrote zone name against zone ID for A and B, and PrivateLink applied with both connections `available`.
- [ ] Both PrivateLink probes returned `upstream_status` 200 and you explained why `ladder.sh routes` printed `MISSING` while traffic worked.
- [ ] The Lattice resource applied; you recorded the invitation status, the endpoint type and the `probe.sh a overlap` answer, plus the open items you saw answered.
- [ ] Exercises 1 to 4 are written, with a record per need and the cost column from `cost.sh`.
- [ ] `./down.sh` finished and `./verify-teardown.sh --allow-edge` ended with a `CLEAN:` line (or you listed the leftovers).
- [ ] Checkpoint 2 was done in 40 minutes with no notes and scored with the key; the total and the weakest question are written down.

## Spaced review

15 minutes, from memory, before the new material. Answers are in [`RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) (Days 6 and 7); open them only after you wrote yours.

1. **Day 7:** why can a peering connection not reach a third VPC, and what do you use instead?
2. **Day 7:** A reaches B but B's reply never arrives. List the places you check, in order.
3. **Day 6:** the three steps of the move to a VPC origin, in order.
4. **Link to today:** Day 7's ladder has eight rungs. Which two are missing from a PrivateLink path, and which new one appears? (Answer: [`SOLUTION.md`](../labs/day08/SOLUTION.md), "Spaced review, item 4".)

## Teardown

Before the checkpoint (it needs no terminal). Remove anything you built by hand in step 5 first, in reverse order. Then `./fault.sh restore` if a drill is active, `./down.sh` (xacct first, so endpoints go before their services and the ALB is released from the NLB; then edge to none, then service; B is destroyed while `ENABLE_ACCOUNT_B` is still `true`), and `./verify-teardown.sh --allow-edge`, which must end with a line starting `CLEAN:`.
`verify-teardown.sh` reports an interface endpoint in `rejected` or `failed` state as a leftover: PrivateLink bills per provisioned hour whatever the association state ([pricing](https://aws.amazon.com/privatelink/pricing/)). Cost of leaving things up, what to do about leftovers in B, and the full removal: [`labs/day08/teardown.md`](../labs/day08/teardown.md). Next: [Checkpoint 2](checkpoint2.md), then [Day 9](capstone.md).
