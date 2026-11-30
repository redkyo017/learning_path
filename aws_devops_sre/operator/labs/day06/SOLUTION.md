# Day 6 solutions

Spoilers for the lab. Open this after your own attempt. The Checkpoint 1 answer key is **not** here: it has its own file, which [`checkpoint1.md`](../../content/checkpoint1.md) links only after the test.

## Predictions

1. Replaced, not updated: CloudFormation lists `Scheme` as "Update requires: Replacement" ([page](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-elasticloadbalancingv2-loadbalancer.html)) and the service layer notes that the provider plan shows `forces replacement`. Also changing: the ALB's listener and the production rule (recreated); the ECS service (new rule ARN) and the ALB alarms (new name suffix). Your plan is the evidence.
2. Errors: the origin is a placeholder name that never resolves from step 3's first apply until the VPC origin is live (the edge README says a request through it fails with a 502 or 504: record which you saw). The edge-first order is not about avoiding the outage; it keeps the distribution from referring to an ALB that is about to disappear, and keeps a VPC origin from being edited under a live distribution (AWS: disassociate first).
3. It resolves, to private addresses in the private subnets' range: an internal ALB's name stays publicly resolvable but resolves to private IPs ([page](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-elasticloadbalancingv2-loadbalancer.html)).
4. The apply fails with `Client.RulesPerSecurityGroupLimitExceeded`: 55 + 55 = 110 against the default 60 ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/limit-access-to-your-origins-using-the-aws-managed-prefix-list-for-amazon-cloudfront/), [knowledge centre](https://repost.aws/knowledge-center/vpc-limit-exceeded-errors)).
5. By itself nothing new: it was a timeout on Day 4 as well (the group dropped your address). What proves the lockdown is the scheme `internal`, the private DNS answer and the absence of a `0.0.0.0/0` rule; the timeout only agrees with them.
6. Up to 15 minutes for the VPC origin ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html)); the distribution then has to reach Deployed too (typically a few minutes; an upper bound: check). Record your own times.

## Steps

- Step 1 baseline: `internet-facing`, PUBLIC addresses, `direct` exit 0, request through CloudFront 200.
- Step 3: the first apply updates the distribution only; the second prints the ALB replacement (compare with exercise 1); the third creates `aws_cloudfront_vpc_origin.alb` and changes the origin entry from a custom origin to a VPC origin. With the service apply the production rule is recreated at blue 100: the guard exists for that. How long the ALB took to come back: check, record it.
- Step 4: see the README's output shapes. In `echo`, the `X-Forwarded-For` entries are the viewer and the edge address; whether the VPC-origin path adds anything is yours to read and write down.

## Exercise 1

See the README table of expected replacements. The third plan before the move stops with the layer's message: `origin_mode = vpc_origin needs an INTERNAL ALB: apply the service layer with alb_internal = true (Day 6 order: edge none -> service -> edge vpc_origin)`. The first plan shows no VPC origin at all (none exists in `public_alb` mode); with a domain it also drops the `origin.<domain>` record. Edge first because only then nothing refers to the old ALB when it is destroyed.

## Exercise 2

(a) 5. (b) 110 and `Client.RulesPerSecurityGroupLimitExceeded`. (c) quota increase, a single port, or the service-managed group; not `0.0.0.0/0`. (d) the layer opens one port, 443 with a domain.

## Exercise 3

Five facts: scheme `internal`; private DNS answer; one prefix-list rule and no world rule; a VPC origin id with status Deployed on the origin entry; a 200 through CloudFront while `direct` times out. A distribution on a custom origin with a public DNS answer means the move is incomplete even if CloudFront answers.

## Exercise 4

(a) Rerun the same edge command with its `-var`; never `./up.sh day6`. (b) The service step has not happened or has failed: run it. (c) Wait past 15 minutes, then the checklist; the page says VPC origin edits take up to 15 minutes too.

## Spaced review, item 3

CloudFront cannot reach the origin: viewers see a 504 (or a 502), per the CloudFront troubleshooting page ([knowledge centre](https://repost.aws/knowledge-center/cloudfront-troubleshoot-504-errors)). The ALB access log is **empty** for those requests, because they never arrive; the evidence is the missing rule in `lockdown.sh state` plus the empty log.
Items 1 and 2: [`RECALL-OPERATOR.md`](../../RECALL-OPERATOR.md), Day 5 (+3 days) and Day 4 (+3 days).
