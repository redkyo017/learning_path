# Day 4 teardown

Order matters: the origin must go before the service and before the certificates.

Always, first, from the repository root:

```sh
cd aws_devops_sre/operator/labs
```

Then, only if they apply: exercise 2's edit to `cloudfront.tf` is still there (`git checkout` drops any edit to that file), and a fault is still active:

```sh
git checkout -- layers/edge/cloudfront.tf
./fault.sh restore
```

Then, always (the first line removes the local drill files):

```sh
./day04/tls-drill.sh clean
./down.sh
./verify-teardown.sh --allow-edge
```

- `down.sh` asks once, puts the edge layer on `origin_mode=none` with the WAF off, then destroys `service`. The distribution (and, with a domain, both ACM certificates and the Route 53 records) stay on purpose; `--allow-edge` reports as allowed, in account A, CloudFront distributions, ACM certificates, WAF log groups and the base layer (ECR repository, VPCs). Without a domain there are no certificates or records.
  A request through the distribution now fails: its origin is a placeholder name.
- `down.sh` and `verify-teardown.sh` warn when a fault record exists in `STATE_DIR`: run `./fault.sh restore` first.
- Safe to rerun after an interruption.

## Cost of leaving the distribution

- A **disabled** distribution "does not accrue charges" ([AWS](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/lambda-edge-how-it-works-tutorial.html)). Under pay-as-you-go you are "billed separately for each service based on your actual usage" ([FAQ](https://aws.amazon.com/cloudfront/faqs/)): an enabled distribution with no traffic has no usage to bill, but I read no page that lists every CloudFront charge, so check before you rely on "free".
- To delete a distribution it must be disabled first; deleting takes a few minutes of propagation; a distribution subscribed to a flat-rate plan cannot be deleted until the plan is cancelled **and the current billing cycle has ended**
  ([AWS](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/HowToDeleteDistribution.html)). Do not subscribe the lab distribution to a plan.
- A Route 53 hosted zone costs $0.50 per month, not prorated, charged when created and on the first of each month ([pricing](https://aws.amazon.com/route53/pricing/)). The labs never create the zone: deleting your own zone is your decision, and deleting a record the labs made is `./down.sh --all`.
- ACM public certificates for integrated services are free ([pricing](https://aws.amazon.com/certificate-manager/pricing/)). CloudFront request and transfer rates in this Region: check (not read).

## Full removal (end of the track, or if you will not return soon)

```sh
./down.sh --all
./verify-teardown.sh
```

With a domain this destroys the edge layer last, after the service listener released the regional certificate. Expect the distribution delete to take several minutes (check: the provider disables, waits for `Deployed`, then deletes).
The second command must end without `LEFTOVER` lines in both Regions and both accounts it can read; if it says it could not check something, that is a failure, not a pass.
