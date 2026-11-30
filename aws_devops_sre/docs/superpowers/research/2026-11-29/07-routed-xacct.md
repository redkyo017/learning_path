# 07 Routed cross-account connectivity (Day 7): peering and Transit Gateway via RAM

Scope: team account A (111111111111) <-> partner account B (222222222222), same Region (ap-southeast-1), routed (L3) options. Spec says Organizations RAM sharing stays OFF, so the RAM invitation step is real.
Sources: AWS Knowledge MCP (skills `transitgateway`, `connecting-vpcs-with-peering`, `aws-networking`; doc pages) and Terraform schema `hashicorp/aws 6.74.0` (`terraform providers schema -json`, registry only). A row with no URL is a derivation and says so. "check" = not resolved by a page; do not fill from memory.

## 1. Recommendations

| # | Recommendation | Evidence (URL) |
|---|---|---|
| R1 | Two VPCs, two accounts, non-overlapping CIDR, either direction needed: VPC peering is the simplest option. A connection is two-way; each owner adds its own routes. | https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html |
| R2 | Peering "MAY be used when both VPCs are controlled and secured and fewer than 10 VPCs are connected. Otherwise ... SHOULD use AWS Transit Gateway." Use this as the decision threshold in the decision record. | https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html |
| R3 | Decide TGW segmentation before creating: default route-table association and propagation are ON, which makes an open mesh. Lab TGW has 2 VPCs, so leave defaults on, but teach the retrofit cost. | skill `transitgateway` references/creating-a-transit-gateway-and-attaching-vpcs.md (retrieve_skill); https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html |
| R4 | One attachment subnet per AZ that holds workloads; use small dedicated subnets (/28 suffices). A resource in an AZ without an attachment subnet cannot reach the TGW. Lab: A's private subnets hold only ENIs (R6 ruling), so use them as attachment subnets. | https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html |
| R5 | Attaching does not add VPC routes. Add a route to the other VPC CIDR in every subnet route table that needs it, in both accounts. | skill `transitgateway` creating reference (retrieve_skill); https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html |
| R6 | Cross-account TGW: owner shares via RAM, consumer creates the VPC attachment, owner accepts it unless `auto_accept_shared_attachments` is on. Keep it off in the lab so the learner sees `pending-acceptance`. | https://repost.aws/knowledge-center/transit-gateway-vpc-cross-account |
| R7 | Use security-group references on peering for least privilege (same Region only). On TGW use them only if both gateway and attachment flags are on, inbound rules only. Otherwise use CIDR rules. | https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-security-groups.html ; https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html |
| R8 | Turn on peering DNS resolution on both sides only if hostnames must resolve to private IPs; each VPC owner sets its own side. Not needed when the app uses the `*.opslab.internal` private-zone names (ruling R4). | https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-dns.html |
| R9 | Do not choose TGW by default. Peering has no hourly charge by itself in the sources seen (check the rate table); a TGW attachment bills per hour to the VPC owner plus per-GB processing. | https://aws.amazon.com/transit-gateway/pricing/ |
| R10 | Diagnose with Reachability Analyzer before changing anything; cross-account analysis needs Organizations trusted access. | https://docs.aws.amazon.com/vpc/latest/reachability/multi-account.html |

## 2. Real use cases (A = team account, B = other account)

| Use case | Option | Direction | Why this option | URL |
|---|---|---|---|---|
| Team app in A calls a partner API in B and B calls back a webhook in A, both private, no overlap | Peering | both | One object, both directions, SG references possible, no per-hour fee in sources | https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html |
| Hub for shared services, 3+ VPCs across accounts, central route control | Transit Gateway via RAM | both | Hub-and-spoke, route tables for segmentation; owner controls TGW, consumers cannot edit TGW route tables | https://docs.aws.amazon.com/prescriptive-guidance/latest/integrate-third-party-services/architecture-3-1.html |
| Move off a peering mesh without dropping sessions | Peering -> TGW cutover | both | Replace both routes of a pair together; keep peering as rollback until hub verified | skill `transitgateway` references/migrating-from-vpc-peering.md (retrieve_skill) |
| Third party attaches a VPC to your TGW but must not alter routing | TGW share, owner-only route tables | consumer to owner | "An acceptor cannot create, modify, or delete the transit gateway route tables" | https://docs.aws.amazon.com/prescriptive-guidance/latest/integrate-third-party-services/architecture-3-1.html |
| Three-tier app across VPCs (web in one, DB in another) with SG-based rules | TGW with SG referencing | web to app to DB (inbound rules) | Rules reference SGs instead of CIDRs; both flags on | https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/ |
| Overlapping CIDR (the lab "overlap VPC") | Peering rejects it, and TGW does not propagate it without NAT rules. Use Day 8 options, or TGW 1:1 NAT (see correction below the table) | n/a | See Quotas/limits | https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html |

**Correction 2026-11-30:** with Transit Gateway managed 1:1 NAT (announced October 2026; a paid add-on billed at Regional NAT gateway rates) overlapping attachments CAN be routed: translate each side to its own NAT CIDR (RFC 1918 or 100.64.0.0/10, same prefix length). A plain route still cannot, because a VPC delivers traffic for its own range locally. Sources: https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat-how-it-works.html ; https://aws.amazon.com/transit-gateway/pricing/ (read 2026-11-30).

## 3. Mechanics and defaults

### Peering (cross-account)
- Requester sends the request; accepter owner accepts; each owner adds routes; update SGs. https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html
- Cross-account request stays `pending-acceptance`; unaccepted request expires after 7 days (168 h, not adjustable). https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-connection-quotas.html
- Overlapping IPv4 or IPv6 CIDR: connection state `failed`; also fails if any one of several CIDRs overlaps. https://docs.aws.amazon.com/cli/latest/reference/ec2/create-vpc-peering-connection.html ; https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html
- No transitive routing; no edge-to-edge (IGW, NAT, VPN, DX, gateway endpoint of the peer unusable). https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html
- You cannot connect to or query the Amazon DNS server in the peer VPC. https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html
- DNS option: with it off, a peer instance's public DNS name resolves to its public IP; on, to its private IP. Needs both VPCs DNS hostnames+resolution on, connection `active`, cannot be set at creation; requester owner sets requester side, accepter owner sets accepter side. https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-dns.html
- Lifecycle visibility: rejected/deleted/expired entries remain visible 2 hours to 2 days. https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html

### Security-group references over cross-account peering (settled)
- Allowed when peering is `active`; the peer VPC may be in another account; reference it as `account-id/sg-id` (example in page `123456789012/sg-1a2b3c4d`); same Region only (not cross-Region, use CIDR). Peer SGs are not shown in the console picker. https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-security-groups.html
- Both inbound and outbound rules can reference an SG across peering; across a transit gateway only inbound rules. https://docs.aws.amazon.com/vpc/latest/userguide/security-group-rules.html
- Rules are not authorised against the referenced SG at Authorize/Revoke time (only existence is checked), so IAM policies naming the referenced SG have no effect. https://docs.aws.amazon.com/vpc/latest/userguide/security-group-rules.html
- With a middlebox in the path a reference does not allow the traffic; use the peer IP or subnet CIDR. https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-security-groups.html
- Terraform: `aws_vpc_security_group_ingress_rule.referenced_security_group_id` is a plain string (schema 6.74.0). RESOLVED (task 7 review, probe of provider 6.74.0 against a localhost stub): the provider ACCEPTS the `<account-id>/sg-...` form and sends `Groups.1.UserId=<account>` with `GroupId`. Switching a rule between `cidr_ipv4` and a referenced SG is planned as a replace (EC2 cannot change the rule type in ModifySecurityGroupRules). Whether EC2 then honours the reference on a live peering is still confirmed only by `describe-security-group-references` in the lab. Evidence: https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-security-groups.html ; https://docs.aws.amazon.com/cli/latest/reference/ec2/describe-security-group-references.html

### Transit Gateway (cross-account)
- Share with RAM; "A transit gateway can be shared across accounts with AWS RAM, even if the accounts are in different organizations". https://docs.aws.amazon.com/prescriptive-guidance/latest/integrate-third-party-services/architecture-3-1.html
- Consumer needs `iam:CreateServiceLinkedRole` (role `AWSServiceRoleForVPCTransitGateway` is auto-created at first attachment); without it "Access Denied". https://repost.aws/knowledge-center/transit-gateway-vpc-cross-account
- Attachment states with auto-accept off: `pending-acceptance` -> (owner accepts) `pending` -> `available`; rejected/deleted/failed entries stay visible 2 hours. https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html
- Subnet rule: one subnet per AZ; resources in an AZ without an attachment subnet cannot reach the TGW; only attachment subnets are entry/exit points; local VPC routes still needed. https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html
- Overlap: a CIDR identical to or overlapping an attached VPC is not propagated (silent: no error, missing routes). https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html (Corrected 2026-11-30: not propagated unless 1:1 NAT rules exist on the attachments, see the correction above.)
- DNS: a TGW does not resolve custom private-hosted-zone names of attached VPCs; associate the zone with each VPC instead. https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html
- Billing: the VPC account owner pays the VPC attachment hour; billing starts when the owner accepts; partial hour = full hour; data processing per GB from VPC to TGW (default charged to the source-attachment account). https://aws.amazon.com/transit-gateway/pricing/ ; https://docs.aws.amazon.com/vpc/latest/tgw/what-is-transit-gateway.html

### RAM without Organizations (settled)
- Principal is an account ID outside the organization, or an in-org account when org sharing is not enabled: the receiver "receive[s] an invitation" and "must accept it". In-org with sharing enabled: no invitation. https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html
- Expiry: transit gateways are in the 7-day list; any resource type not in that list gets 12 hours, after which the principal is disassociated and the invitation cannot be accepted. Full list read in fix round 1; the 7-day types are only: Aurora DB clusters; EC2 capacity reservations and dedicated hosts; License Manager configurations; Outposts local gateway route tables, outposts, sites; Route 53 forwarding rules; and VPC customer-owned IPv4 addresses, prefix lists, subnets, traffic mirror targets, transit gateways, transit gateway multicast domains. VPC Lattice types (service, service network, resource configuration, resource gateway) are NOT on the list, so by the page's rule an invitation to a Lattice share lasts 12 HOURS, then the principal is disassociated and the invitation can no longer be accepted (re-share to retry). Shares to a non-org account: accept in time. https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html
- CLI sequence: `create-resource-share --principals <acct> --allow-external-principals`, receiver `get-resource-share-invitations` then `accept-resource-share-invitation --resource-share-invitation-arn ...`. https://repost.aws/knowledge-center/transit-gateway-vpc-cross-account
- Console: RAM > Shared with me > Resource shares > Accept resource share. https://docs.aws.amazon.com/vpc/latest/tgw/share-accept-tgw.html
- An SCP denying `ram:AcceptResourceShareInvitation` blocks this path (and in-org shares do not generate invitations). https://docs.aws.amazon.com/ram/latest/userguide/security-scp.html
- Leaving/moving organizations disassociates org-ID principals; existing attachments keep working but new ones cannot be made. https://aws.amazon.com/blogs/networking-and-content-delivery/migrating-accounts-between-aws-organizations-from-a-network-perspective/
- Since 2026-02-27 new RAM shares can set `RetainSharingOnAccountLeaveOrganization`. https://aws.amazon.com/blogs/architecture/how-a-global-payment-processor-preserved-aws-ram-shares-and-lake-formation-permissions-during-an-aws-organizations-migration/

### Security-group referencing over TGW (settled rule types, AZ exclusions)
- Feature: inbound rules only; outbound not supported; needs "enabled for both a transit gateway and its VPC attachments". https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html
- Defaults (blog): TGW level disabled (also existing TGWs); attachment level enabled; result enabled only if both on. https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/
- Both VPCs attached to the same TGW, same Region; not across TGW peering. https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html
- Not supported: attachments in AZ `use1-az3`; PrivateLink endpoints (use CIDR rules); Outposts, Wavelength, listed Local Zones (includes `ap-southeast-1-mnl-1a`); across GWLB/Network Firewall inspection; third-party middlebox; multicast. EFS works only with allow-all egress on the EFS interfaces. https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html ; https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/
- Disabling it drops traffic that relied only on referenced rules; deleting an attachment or a referenced SG makes rules stale: run `describe-security-group-references` and `describe-stale-security-groups` first. https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/
- Cross-account SG referencing over TGW (fix round 1: the earlier "no statement found" was wrong). The launch blog, use case 3 / Figure 6 (shared VPC model, Account 1 and Account 5), says: "Cross-referencing security groups from a VPC in a different AWS account through Transit Gateway is now possible". Its CLI example uses `--source-group` with `--groupowner`; the CLI reference lists the flag as `--group-owner` (https://docs.aws.amazon.com/cli/latest/reference/ec2/authorize-security-group-ingress.html). Caveats: the blog scenario is shared VPCs behind one TGW (the TGW itself shared via RAM is implied, not spelled out); the TGW user guide page and whitepaper table still disagree (conflict C1); the Reachability Analyzer has `SG_REFERENCING_SUPPORT` / `SG_REFERENCES_NOT_PRESERVED` codes for when a hop discards SG info. Ruling R9 stands: default sg_mode=cidr, reference over TGW is a labelled experiment; controller may revisit R9 now that the blog supports it. https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/ ; https://docs.aws.amazon.com/vpc/latest/reachability/explanation-codes.html

## 4. Quotas and limits

| Item | Value | URL |
|---|---|---|
| Active peering connections per VPC | 50 default, adjustable to 125 | https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-connection-quotas.html |
| Outstanding peering requests | 25 | same |
| Unaccepted peering request expiry | 1 week, fixed | same |
| TGW attachments per Region hub | up to 5,000 | https://docs.aws.amazon.com/whitepapers/latest/aws-vpc-connectivity-options/amazon-vpc-to-amazon-vpc-connectivity-options.html |
| TGW bandwidth per VPC attachment per AZ | up to 100 Gbps each direction (page says contact SA/TAM to adjust) | https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html |
| TGW packets per second per VPC attachment per AZ | up to 7,500,000 | same |
| TGW routes per route table, other quotas | check (not in retrieved chunk) | https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html |
| RAM invitation window | 7 days (TGW) / 12 h (types not listed) | https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html |
| Peering MTU | Same Region 9001 bytes; inter-Region 8500 bytes (page read in full, fix round 1). Conflict: an older blog says inter-Region peering is limited to 1500 (https://aws.amazon.com/blogs/networking-and-content-delivery/best-practices-and-considerations-to-migrate-from-vpc-peering-to-aws-transit-gateway/); prefer the docs page. Course is same-Region so 9001. | https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html |
| Prices (ap-southeast-1 attachment hour, per GB) | check; the one number seen is us-east-2 ($0.05/h attachment, $0.02/GB), not this Region. Spec's $0.07/h is unverified (per ruling R8 the spec price table is authoritative; annotation added in fix round 1) | https://aws.amazon.com/transit-gateway/pricing/ ; https://docs.aws.amazon.com/sap/latest/general/rise-connection-vpc.html |

## 5. Failure modes -> evidence -> fix (read-only evidence commands)

| Symptom | Evidence | Fix | URL |
|---|---|---|---|
| Peering stays `pending-acceptance` | `aws ec2 describe-vpc-peering-connections` shows status; cross-account needs manual accept; expires after 7 days | accept in B (or recreate) | https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html |
| Peering `failed` | same command; status failed on overlap | re-address; or use Day 8 PrivateLink/Lattice | https://docs.aws.amazon.com/cli/latest/reference/ec2/create-vpc-peering-connection.html |
| Active peering, no traffic | route table per subnet lacks peer CIDR; SG lacks peer; NACL | add route in BOTH VPCs (one-sided = asymmetric), allow SG/NACL; Reachability Analyzer | https://docs.aws.amazon.com/vpc/latest/peering/troubleshoot-vpc-peering-connections.html |
| Peer hostname resolves to public IP | `dig` from instance returns public IP | enable DNS option on both sides, each owner own side | https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-dns.html |
| TGW attachment created, no traffic | VPC route tables have no TGW route | add VPC-side routes | skill `transitgateway` creating reference (retrieve_skill) |
| One AZ cannot reach hub | attachment has no subnet in that AZ | add subnet per AZ | https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html |
| After attach, routes missing, no error | `get-transit-gateway-route-table-propagations`/route search lacks CIDR; VPC CIDR overlaps | re-address, or TGW 1:1 NAT rules on the attachment (paid add-on; see the correction above) | https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html |
| Attachment stuck `pending-acceptance` | `describe-transit-gateway-vpc-attachments` in A | owner accepts (accepter resource) or enable auto-accept | https://repost.aws/knowledge-center/transit-gateway-vpc-cross-account |
| B cannot see the TGW | `aws ram get-resource-share-invitations` in B shows PENDING, or invitation expired | accept, or re-share | https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html |
| `Access Denied` on attachment create in B | missing `iam:CreateServiceLinkedRole` | grant it | https://repost.aws/knowledge-center/transit-gateway-vpc-cross-account |
| SG-referenced rule silently blocks over TGW | `describe-security-group-references`; TGW or attachment flag off | enable both flags or use CIDR | https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/ |
| Sessions drop during peering -> TGW cutover | forward and return routes switched apart | switch both together; keep peering until verified | skill `transitgateway` migrating reference (retrieve_skill) |
| Path blocked, cause unknown | Reachability Analyzer explanation code (page read, fix round 1). Lab-relevant codes: `ENI_SG_RULES_MISMATCH` (SG has no inbound/outbound rule that applies), `SUBNET_ACL_RESTRICTION` (NACL), `NO_ROUTE_TO_DESTINATION` (no applicable route), `PCX_REQUIRES_ADDRESS_IN_VPC_CIDR`, `DISCONNECTED_VPCS` (listed in the page's "Configuration" code group, not the "Path is not reachable" group read first), `TGW_RTB_NO_ROUTE_TO_TGW_ATTACHMENT`, `TGW_ATTACH_MISSING_TGW_RTB_ASSOCIATION`, `TGW_ROUTE_AZ_RESTRICTION` (attachment needs a subnet in that AZ), `TGW_ATTACH_VPC_AZ_RESTRICTION`, `SG_REFERENCING_SUPPORT` (attachment has SG referencing off, SG info discarded), `SG_REFERENCES_NOT_PRESERVED`, `UNKNOWN_PEERED_SGS` (peer VPC in another account: SG-referencing rules treated as inaccessible and traffic denied in the analysis, so cross-account SG-reference peering can look blocked in RA), `NO_POSSIBLE_DESTINATION` (destination in another account: enable cross-account analyses), `MORE_SPECIFIC_ROUTE`, `HIGHER_PRIORITY_ROUTE`, `VPCE_INTRA_VPC_TRAFFIC`, `VPCE_SERVICE_NOT_INSTALLED_IN_AZ`. The "Configuration" and "Search filter" code groups at the end of the page were not read. | follow the code | https://aws.amazon.com/blogs/networking-and-content-delivery/visualize-and-diagnose-network-reachability-across-aws-accounts-using-reachability-analyzer/ ; https://docs.aws.amazon.com/vpc/latest/reachability/explanation-codes.html |

## 6. Practice (fit and cost)

| Drill | Fit to Day 7 | Cost note | URL |
|---|---|---|---|
| KC: attach a VPC to a TGW in another account (share, accept, attach, accept attachment) | Exactly the A/B flow; do it with CLI first, then Terraform | TGW attachment hourly while up; delete same day | https://repost.aws/knowledge-center/transit-gateway-vpc-cross-account |
| Tutorial: create a TGW with the VPC console | Single-account warm-up | same | https://docs.aws.amazon.com/vpc/latest/tgw/tgw-getting-started-console.html |
| Troubleshoot a peering connection checklist | Blind-fault drill (route, SG, NACL) | none | https://docs.aws.amazon.com/vpc/latest/peering/troubleshoot-vpc-peering-connections.html |
| Cross-account Reachability Analyzer walkthrough | Diagnose A to B path | cross-account analyses have no extra charge; needs Organizations trusted access | https://aws.amazon.com/blogs/networking-and-content-delivery/visualize-and-diagnose-network-reachability-across-aws-accounts-using-reachability-analyzer/ |
| KC: troubleshoot cross-account TGW issues | Fault catalogue | none | https://repost.aws/knowledge-center/transit-gateway-cross-account-issues |
| AWS workshop for peering/TGW | No workshop URL surfaced by the MCP searches. check | n/a | n/a |

## 7. Terraform notes (schema hashicorp/aws 6.74.0; URL = schema 6.74.0)

Provider aliases: default = A, `aws.partner` = B. Every resource also has a per-resource `region` argument in this version (schema 6.74.0).

| Resource | Required | Key optional / computed | Notes |
|---|---|---|---|
| `aws_vpc_peering_connection` (A) | `vpc_id`, `peer_vpc_id` | `peer_owner_id`, `peer_region`, `auto_accept`, blocks `requester{allow_remote_vpc_dns_resolution}`, `accepter{...}`, `timeouts`; computed `accept_status` | Cross-account: set `peer_owner_id`; leave `auto_accept` false (skill `connecting-vpcs-with-peering` says auto-accept works only same account; https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html). Which side may set which options block: see options resource. |
| `aws_vpc_peering_connection_accepter` (B provider) | `vpc_peering_connection_id` | `auto_accept`, `accepter{}`, `requester{}`; computed `vpc_id`, `peer_vpc_id`, `peer_owner_id`, `peer_region`, `accept_status` | Accept in B. |
| `aws_vpc_peering_connection_options` | `vpc_peering_connection_id` | `accepter{allow_remote_vpc_dns_resolution}`, `requester{...}` | One per owner side: A sets requester, B (alias) sets accepter, because each owner edits its own side (page above). Needs `active`. |
| `aws_ec2_transit_gateway` | none | `description`, `auto_accept_shared_attachments`, `default_route_table_association`, `default_route_table_propagation`, `dns_support`, `security_group_referencing_support`, `vpn_ecmp_support`, `multicast_support`, `encryption_support`, `amazon_side_asn`, `transit_gateway_cidr_blocks`; computed `arn`, `owner_id`, `association_default_route_table_id`, `propagation_default_route_table_id` | All flag args are strings ("enable"/"disable"): value set is check (schema gives type only). |
| `aws_ram_resource_share` (A) | `name` | `allow_external_principals` (bool), `permission_arns`, block `resource_share_configuration{retain_sharing_on_account_leave_organization}` | Non-org target needs external principals allowed (CLI flag is `--allow-external-principals`). Whether the TF default is true: check. |
| `aws_ram_resource_association` | `resource_arn`, `resource_share_arn` | | Resource = TGW ARN (`aws_ec2_transit_gateway.arn`). |
| `aws_ram_principal_association` | `principal`, `resource_share_arn` | | Principal = `222222222222`. |
| `aws_ram_resource_share_accepter` (B provider) | `share_arn` | computed `invitation_arn`, `status`, `resources`, `sender_account_id` | THE accept step for non-org sharing. If org sharing were on, accepting is not needed and this resource would fail (check message). |
| `aws_ram_sharing_with_organization` | none | | Enables org sharing; do NOT use in this lab (spec). |
| `aws_ec2_transit_gateway_vpc_attachment` (B provider) | `transit_gateway_id`, `vpc_id`, `subnet_ids` (set) | `dns_support`, `ipv6_support`, `appliance_mode_support`, `security_group_referencing_support`, `transit_gateway_default_route_table_association` (bool), `..._propagation` (bool); computed `vpc_owner_id` | Depends_on the RAM accepter, otherwise TGW ID is not visible in B. |
| `aws_ec2_transit_gateway_vpc_attachment_accepter` (A) | `transit_gateway_attachment_id` | `transit_gateway_default_route_table_association/propagation` (bool) | Owner-side accept; not needed when `auto_accept_shared_attachments = "enable"`. Same-account attachment in A needs no accepter. |
| `aws_ec2_transit_gateway_route_table`, `_association`, `_propagation`, `aws_ec2_transit_gateway_route` | table: `transit_gateway_id`; assoc/prop: `transit_gateway_attachment_id`, `transit_gateway_route_table_id` | assoc: `replace_existing_association`; route: `destination_cidr_block`, `blackhole`, `transit_gateway_attachment_id` | Only needed when defaults are disabled. |
| `aws_route` (VPC-side) | n/a here | `vpc_peering_connection_id` / `transit_gateway_id` | Not re-dumped; confirm names with `terraform providers schema` before authoring (check). |
| `aws_vpc_security_group_ingress_rule` | `ip_protocol`, `security_group_id` | `referenced_security_group_id`, `cidr_ipv4`, `prefix_list_id`, `from_port`, `to_port` | Prefer this over inline rules. |
| `aws_route53_zone_association` / `aws_route53_vpc_association_authorization` | zone assoc: `zone_id`, `vpc_id`; auth: `zone_id`, `vpc_id` | `vpc_region` | Cross-account PHZ: authorise in zone owner account, associate in VPC owner account (KC: https://repost.aws/knowledge-center/route53-private-hosted-zone). Needed for TGW (no PHZ resolution through the hub). |

Data sources useful for cross-account: `aws_ram_resource_share` exists (schema 6.74.0).

## 8. Conflicts and unknowns

| # | Conflict / unknown | Detail | Resolution |
|---|---|---|---|
| C1 | Whitepaper vs docs on TGW SG referencing | Whitepaper comparison table (page undated in MCP result): "Security group cross-referencing: VPC peering Supported; Transit Gateway Not supported" https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-vpc-solution.html . TGW user guide and the launch blog: supported, inbound only, with listed exclusions https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html , https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/ (blog date not exposed: check). Whitepaper page (read in full, fix round 1) Table 1 "Security group cross-referencing" row: VPC peering Supported; Transit VPC, Transit Gateway, PrivateLink, Cloud WAN Not supported; VPC Lattice Not applicable. Same table: TGW 5000 attachments per Region, ~100 Gbps burst per attachment per AZ; PrivateLink 10 Gbps per AZ scaling to 100; Lattice 500 VPC associations per service. The companion page https://docs.aws.amazon.com/whitepapers/latest/aws-vpc-connectivity-options/amazon-vpc-to-amazon-vpc-connectivity-options.html (read) says peering is not transitive, TGW up to 5,000 attachments and TGW peering only static routes, PrivateLink endpoint services only in the Region where created. | Treat the table as stale on the TGW row (blog and TGW user guide are specific and newer in kind); teach the working rule set above. Whitepaper revision date: not shown (check). Also read for the spec: the SRA network page (https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html, sections Network architecture, Network Access Analyzer start, RAM, Lattice read; Verified Access, edge, CloudFront, WAF, Shield, ACM, Route 53, Network Firewall sections NOT read): peering MAY be used under 10 VPCs else SHOULD use TGW; PrivateLink for one-way client-server and overlapping IPs; RAM outside the org starts an invitation the recipient must accept, a deliberate consent step. |
| C2 | Default for attachment flag in SDK docs | SDK page (generated 2026-11-20) `TransitGatewayVpcAttachmentOptions`: "enabled by default" vs `ModifyTransitGatewayVpcAttachmentRequestOptions`: "disabled by default". Blog: attachment default enabled, TGW default disabled. | Lab sets both flags explicitly. https://docs.aws.amazon.com/sdk-for-ruby/v3/api/Aws/EC2/Types/TransitGatewayVpcAttachmentOptions.html ; https://docs.aws.amazon.com/sdk-for-ruby/v3/api/Aws/EC2/Types/ModifyTransitGatewayVpcAttachmentRequestOptions.html |
| C3 | Peering SG-ref region | Peering basics says SG reference when "both VPCs are in the same Region"; peering SG page says cannot reference a peer SG in another Region. Consistent; recorded for completeness. | n/a |
| U1 | SG referencing over TGW across accounts | RESOLVED for existence: launch blog says cross-account referencing through TGW is possible (shared-VPC scenario, Figure 6) | Lab still needed to confirm the course's two-account topology; R9 default cidr stays | https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-security-group-referencing-for-aws-transit-gateway/ |
| U2 | Terraform value sets for string flags (the `referenced_security_group_id` `<account>/sg-...` form is settled, see Mechanics) | schema has types only | check |
| U3 | `aws_ram_resource_share` `allow_external_principals` default | schema has type only | check |
| U4 | TGW and peering per-Region prices | no ap-southeast-1 figure retrieved | check on https://aws.amazon.com/transit-gateway/pricing/ |
| U5 | RAM invitation expiry for VPC Lattice shares | RESOLVED: list read in full; Lattice not on the 7-day list, so 12 hours | https://docs.aws.amazon.com/ram/latest/userguide/working-with-shared-invitations.html |

## 9. Query log (AWS Knowledge MCP)

| # | Tool | Query / target | Used |
|---|---|---|---|
| 1 | search (agent_skills) | transit gateway peering VPC connectivity skill | skill names |
| 2 | retrieve_skill | `transitgateway`, refs `creating-a-transit-gateway-and-attaching-vpcs.md`, `migrating-from-vpc-peering.md` | R3-R5, cutover |
| 3 | retrieve_skill | `connecting-vpcs-with-peering` + `references/vpc-peering-connection.md` | accept step, DNS, SG |
| 4 | retrieve_skill | `aws-networking` (router skill: states TGW/VPC endpoint/PrivateLink not covered; no AZ or SG facts) | scope only |
| 5 | search + read | TGW SG referencing limitations; read tgw-vpc-attachments.html; read launch blog | section 3 |
| 6 | search | TGW share via RAM without Organizations | RAM rules |
| 7 | read | repost KC transit-gateway-vpc-cross-account; peering basics | R6, peering |
| 8 | search | peering SG references cross-account; SG rules page | R7 |
| 9 | search | peering quotas / expiry; peering DNS; TGW quotas; TGW pricing | section 4 |
| 10 | search | whitepaper comparison table | C1 |
| 11 | search | Reachability Analyzer cross-account; KC TGW cross-account | R10 |
| 12 | search | PHZ cross-account association | Terraform row |
| 13 | schema | `terraform providers schema -json` for the resources in section 7 (hashicorp/aws 6.74.0, `init -backend=false`, scratchpad `schema-d`) | section 7 |

## 10. Task 15 additions (read 2026-11-29 with the AWS Knowledge MCP)

- Peering lifecycle (https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html): `failed` stays visible to the requester 2 hours and cannot be accepted, rejected or deleted; `pending-acceptance` expires after 7 days; `expired` stays visible to both owners 2 days. Step 4 of the page: with both VPCs in the same Region a peer security group can be referenced.
- Transit Gateway pricing page (https://aws.amazon.com/transit-gateway/pricing/): the VPC account owner is billed hourly for its attachment; billing starts when the gateway owner accepts; a partial hour is a full hour; data processing is charged per GB sent from a VPC to the gateway, to the VPC owner who sends. The page's worked example is another Region ($0.05 per attachment-hour); ap-southeast-1 figures stay the spec table (R8). The peering rate for this Region: still check.
