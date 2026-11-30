# Refresh log

## 2026-11-30: operator track added; delivery-track facts corrected

Added the operator track in [`operator/`](operator/README.md). Changes to existing delivery-track files:

| File | Change | Why / source |
|---|---|---|
| `README.md` | Added "Two tracks" routing table and the operator day index | New track; Day 9-11 pages are linked through the operator day table |
| `COST.md` | New "Operator track" section, per-lab recompute from ap-southeast-1 prices | Spec price table (AWS public price list, 2026-11-18 to 25): see the arithmetic in the section. Delivery-track us-east-1 figures left as they were |
| `STRATEGY.md` | CodeCommit row rewritten | CodeCommit closed to new customers 2024-07-25 and is available again from 2025-11-25: [document history](https://docs.aws.amazon.com/codecommit/latest/userguide/history.html), [announcement](https://aws.amazon.com/blogs/devops/aws-codecommit-returns-to-general-availability/) |
| `content/day02.md` | "Why GitHub and not CodeCommit" corrected | same sources |
| `labs/day00/README.md` | Step 6 corrected; ap-southeast-1 Region note added | same sources; the Region note lists what to check by hand, nothing was run in that Region |
| `content/day03.md` | Short section on native ECS blue/green, CodeDeploy lab unchanged | [migration guide](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/migrate-codedeploy-to-ecs-bluegreen.html), [ALB setup](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/alb-resources-for-blue-green.html) |
| `content/GLOSSARY.md` | Added: Native ECS blue/green, Network ACL (versus security group), Overlapping CIDR, Transit Gateway 1:1 NAT, VPC origin (CloudFront), Web ACL | Operator Days 3, 5, 6, 7; [TGW 1:1 NAT](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat-how-it-works.html), [VPC origins](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html) |
| `docs/superpowers/specs/2026-11-29-platform-operator-track-design.md` | SG vs NACL wording; ALB-in-private-subnets timing (Day 6, not Day 5); no-domain TLS drill is local openssl; budget alerts ACTUAL at $10 and $15; overlap and Transit Gateway 1:1 NAT; capstone overrun uses the same prefix after destroy-first | Plain reasons: both SG and NACL drops look like timeouts; the ALB self-signed cert was replaced by a local openssl drill; a forecast alert needs about five weeks of data; 1:1 NAT makes overlap routable; destroy-first removes the prefix collision; [TGW 1:1 NAT](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat-how-it-works.html) |
| `operator/README.md`, `operator/labs/layers/*/README.md` | `#` comments moved out of pasted shell blocks into prose (macOS zsh does not ignore them); stale "not written yet" removed; WAF log-group claim reworded to what [the page](https://docs.aws.amazon.com/waf/latest/developerguide/logging-cw-logs.html) says; overlap wording updated for 1:1 NAT; research-brief pointers made links | macOS zsh does not ignore `#` in pasted blocks; 1:1 NAT |

Not changed: delivery-track Terraform, labs for Days 1-5, the delivery track's prices. Those still use us-east-1 and have not been re-checked in this refresh.
