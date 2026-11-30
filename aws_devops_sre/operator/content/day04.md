# Day 4 — DNS, ACM, CloudFront

Time: 180 minutes (limit 180). Order: spaced review first (15), then lab step 1 (the three apply prompts need you, the waits do not), then the concepts while the waits run.

| Block | Min |
|---|---|
| Spaced review (do it first) | 15 |
| Concepts (this file) | 35 |
| Build and break: steps 1 to 7, exercises 1 to 4 and the local TLS drill (budget per step below) | 90 |
| Blind fault (step 8) | 25 |
| Self-check and teardown | 15 |

Account B is not needed. A domain is **optional**: every step has a no-domain version, and the lab is complete without one (see "No-domain variant" below).
You need the image from Day 2 (`./build-push.sh` once), because `./up.sh day4` brings up the `service` layer too.

## Why this matters

CloudFront sits in front of the ALB you built on Days 2 and 3, and it changes three things you used to read directly: **who the origin sees** (a CloudFront server, not the user),
**what the origin sees** (a different `Host`, an added `X-Forwarded-For`), and **whether it is asked at all** (the cache). At work, "the page is stale", "the certificate will not attach" and
"the app thinks everyone is one IP" are all edge problems that look like app problems. Today you read each one from evidence: response headers, certificate status and the policy ids on the distribution.

Cost: one distribution, no WAF today. ACM public certificates are free for use with integrated services such as CloudFront and ALB ([pricing](https://aws.amazon.com/certificate-manager/pricing/)). CloudFront request and transfer rates in this Region: check (not read). A domain adds a Route 53 hosted zone: $0.50 per month, not prorated
([pricing](https://aws.amazon.com/route53/pricing/)); you may already own one.

## Predict first

Write these in a scratch file before you run anything.

1. A CloudFront distribution serves `app.example.com` and its ALB is in `ap-southeast-1`. In which Region does each of the two ACM certificates (viewer side, origin side) have to be requested?
2. `GET /cache/7` returns `Cache-Control: public, max-age=60`. You request it five times in 10 seconds through a distribution that honours the origin's header. Which `X-Cache` values do you expect, and what does `Age` do?
3. You then request `/cache/7?lang=en` and `/cache/7?lang=fr`. The cache policy keys no query string. Same object or two? What does that mean for an app that translates by `?lang=`?
4. You call `/echo` through CloudFront. Which `Host` does the app see: the name you typed, the `*.cloudfront.net` name, or the ALB's name? Whose IP is the first entry of `X-Forwarded-For`?
5. An ACM certificate is `Issued` today. In which situations does it stop renewing by itself: (a) you delete its validation CNAME, (b) you import a certificate from a file, (c) you detach it from the distribution or listener so nothing uses it?
6. After the apply finishes, is the distribution serving the new setting everywhere? What word does the API use for "yes"?

## Core concepts

### Two certificates, two Regions

CloudFront serves one certificate to viewers; the ALB serves another to CloudFront. They are **different certificates in different Regions**:

- **Viewer side (CloudFront):** request or import it in `us-east-1`, whatever Region the app runs in. A certificate in another Region cannot be attached
  ([CloudFront requirements](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-and-https-requirements.html)).
- **Origin side (ALB):** request it in the ALB's own Region, `ap-southeast-1` here ([knowledge centre](https://repost.aws/knowledge-center/elb-ssl-tls-certificate-https)).

The edge layer builds both when `DOMAIN_NAME` is set: `use1` for `<domain>` and `regional` for `origin.<domain>`. The origin name exists because the certificate the origin returns must contain the origin domain
name, or the forwarded `Host` ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html)), and an `*.elb.amazonaws.com` name never
matches an ACM public certificate. A self-signed or expired certificate or a broken chain at the origin makes CloudFront drop the connection and return **502** with `X-Cache: Error from cloudfront` (same page).

### DNS validation, and why it sticks

With DNS validation ACM gives you a CNAME `_<hash>.<domain>` pointing to `_<hash>.acm-validations.aws.`. Wildcard and apex share one record. It must be in a **public** hosted zone: a private zone cannot prove ownership.
ACM re-checks by itself; you cannot trigger it ([DNS validation](https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html)). Typical propagation is about 30 minutes, issuing can take hours, and a request
that never validates **times out after 72 hours** and must be requested again ([blog](https://aws.amazon.com/blogs/security/easier-certificate-validation-using-dns-with-aws-certificate-manager/)).
The five usual reasons for `Pending validation` are on one page: wrong zone or private zone, a typo, the DNS provider appended the domain a second time, a TXT record at the same name as the CNAME, and broken DNSSEC
([knowledge centre](https://repost.aws/knowledge-center/acm-certificate-pending-validation)). Each has a `dig` check; `edge-probe.sh dns` runs them.

### Validity and renewal

Public certificates issued or renewed from 2026-02-18 are valid **198 days** (was 395); ACM starts renewing 45 days before expiry, and older 398-day certificates 60 days before
([announcement](https://aws.amazon.com/about-aws/whats-new/2026/02/aws-certificate-manager-updates-default/)). Renewal has **two conditions**: the certificate must be **in use** by an integrated service and the validation CNAME must still be in place. "ACM automatically renews your certificate as long as the certificate is in use and your CNAME record remains in place";
you stop renewal "either by removing the certificate from the AWS service with which it is associated or by deleting the CNAME record"
([DNS validation](https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html), re-read 2026-11-29). A certificate that nothing uses, or whose record is gone, lives to its end date and then expires. Imported certificates do not auto-renew; ACM-issued ones do.
That matters for this lab: with a domain, `down.sh` leaves the viewer certificate attached to the distribution but releases the regional certificate (the ALB listener is gone), so the regional one is no longer renewed.
The validity keeps shrinking (under 100 days from 2027-03-15, under 47 from 2029-03-15, per the [FAQ](https://aws.amazon.com/certificate-manager/faqs/)), so a manual process has a short life. After a renewal CloudFront can take up to 24 hours to show the new dates
([knowledge centre](https://repost.aws/knowledge-center/acm-certificate-not-appearing-cloudfront)).

### Cache policy and origin request policy

Two policies per behaviour, two different jobs:

- **Cache policy:** TTLs and the **cache key**. Everything in the key is also sent to the origin.
- **Origin request policy:** extra values sent to the origin that are **not** in the key. It can only be used together with a cache policy on the same behaviour.
  The interaction table says a cache-policy allow list overrides an origin-request block list
  ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-how-origin-request-policies-and-cache-policies-work-together.html)).

Rule of thumb: key only what changes the response; send the rest through the origin request policy
([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/improve-your-website-performance-with-amazon-cloudfront/)).
Too little in the key: one user's page is served to another. Too much: every value makes its own cached copy and the hit ratio collapses.

Cache policy query string behaviour has four values: `none`, `whitelist` (only the listed names), `allExcept`, `all`
([API](https://docs.aws.amazon.com/aws-sdk-php/v3/api/api-cloudfront-2020-05-31.html)).

### What the edge layer really does

| Path | Cache policy | Origin request policy |
|---|---|---|
| default (everything else) | managed `CachingDisabled` (`4135ea2d-...`, TTLs 0, nothing keyed) | managed `AllViewerExceptHostHeader` (`b689b0a8-...`) |
| `/cache/*` | custom `opslab-honour-origin-cache-control`: min 0, default 0, max 86400; keys **no** header, cookie or query string | same |

- **Honour-origin:** CloudFront follows the origin's `Cache-Control` between the policy's min and max; with no header it uses the default TTL, here 0, so nothing is cached
  ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/accelerate-and-protect-your-websites-using-amazon-cloudfront-and-aws-waf/)). Min 0 matters: `CachingOptimized` has min 1 and would cache even `no-store`
  ([managed policies](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html)).
- **Why not `UseOriginCacheControlHeaders`:** it keys `Host` and all cookies, which splits the cache and sends the viewer `Host` to the origin (same page).
- **Host:** `AllViewerExceptHostHeader` drops the viewer's `Host`; CloudFront sets it to the origin domain name
  ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html)). Behind it, the ALB listener rule and the certificate see the origin name.
- **Viewer protocol:** `redirect-to-https` on both. **Origin:** with a domain, HTTPS 443 to `origin.<domain>`; without one, HTTP 80 to the ALB DNS name.
- **ALB security group:** one rule, the CloudFront origin-facing **prefix list**, on **one** port: 80 without a domain, 443 with one. The list counts 55 rules against the default quota of 60, so a second port would not fit. A direct request from your laptop does not match the list and times out.

### Reading cache evidence

`X-Cache` says `Hit from cloudfront`, `RefreshHit from cloudfront`, `Miss from cloudfront` or `Error from cloudfront`; `Age` is the seconds the object has been in cache. Compare `Cache-Control: max-age` with `Age`:
a hit with `Age` below `max-age` is expected, a miss every time with no `Age` means the object is not cacheable or the key varies
([knowledge centre](https://repost.aws/knowledge-center/cloudfront-custom-object-caching)). Only responses to GET and HEAD are cached (this layer sets `cached_methods` to exactly those; [behaviour settings](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesCacheBehavior.html)). Which edge location answered is in `X-Amz-Cf-Pop`.
Whether a second request from you always reaches the same location: check, and record what `edge-probe.sh headers` shows.

### Client IP and Host behind CloudFront

Without a viewer `X-Forwarded-For`, CloudFront adds one with the TCP-connection address; with one, CloudFront **appends** the connection address at the end. A load balancer then appends the CloudFront edge
address: `192.0.2.2,192.0.2.199` ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/RequestAndResponseBehaviorCustomOrigin.html)).
So the **first** entry is whatever the client wrote; only the entries added by your own infrastructure can be trusted. AWS says plainly that these headers can be spoofed
([knowledge centre](https://repost.aws/knowledge-center/waf-ipset-rules-alb-cloudfront)). Our `/echo` takes the first entry as `client_ip`: that is a lab simplification, and you will exploit it. Which entries can an application believe, and which can the caller write? Exercise 3 asks you to work that out from the `echo` output. The distribution has IPv6 enabled, so an entry may be an IPv6 address: count entries, not dots.

### How long a distribution takes

A distribution is `Deployed` when its information has reached all edge locations. AWS says changes "typically" propagate in a few minutes
([features](https://aws.amazon.com/cloudfront/features/), [status](https://docs.aws.amazon.com/sdk-for-cpp/latest/api/aws-cpp-sdk-cloudfront/html/class_aws_1_1_cloud_front_1_1_model_1_1_distribution.html)).
An upper bound for an update: check; `edge-probe.sh wait` polls for 20 minutes. Certificate validation for a domain can take hours.

## AWS guidance

### Recommendations

1. **Request the CloudFront certificate in `us-east-1` and the ALB certificate in the ALB's Region** ([CloudFront requirements](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-and-https-requirements.html)).
2. **Use DNS validation, keep the validation CNAME, and keep the certificate attached to a service**: renewal needs both, and removing either stops it ([DNS validation](https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html)).
3. **Put only values that change the response into the cache key**; send the rest in an origin request policy
   ([policies](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-how-origin-request-policies-and-cache-policies-work-together.html)).
4. **Prefer managed policies by id; write a custom cache policy only for a keyed value** ([managed cache policies](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html)).
5. **Raise the minimum TLS version with a custom domain and an ACM certificate.** With the default `*.cloudfront.net` certificate CloudFront sets it to `TLSv1` whatever you write
   ([API](https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_ViewerCertificate.html)). The layer uses `TLSv1.2_2021`; that is our inference from the list of valid values (check the supported-protocols page before copying it).
6. **Check that an alternate domain is not already on another distribution** before you add it (`CNAMEAlreadyExists`) ([move a domain](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/alternate-domain-names-move.html)).
7. **Use an alias A (and AAAA) record to the distribution, not a CNAME at the apex** ([knowledge centre](https://repost.aws/knowledge-center/route-53-create-alias-records)).

### Use cases

- **Dynamic app with cacheable paths on one distribution:** default behaviour uncached, one path pattern cached with a policy that keys nothing extra ([blog](https://aws.amazon.com/blogs/networking-and-content-delivery/improve-your-website-performance-with-amazon-cloudfront/)). That is this layer.
- **A hit ratio lost to over-keying:** a `User-Agent` header or all cookies in the key creates one copy per value; use CloudFront's device headers instead (same blog).
- **Same domain, two Regions' certificates:** the validation CNAME token works for any Region, so the cert can be re-created elsewhere ([DNS validation](https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html)). Our two certificates have different names (`<domain>`, `origin.<domain>`), so they need two records.

### Practice

- [Pending validation checklist](https://repost.aws/knowledge-center/acm-certificate-pending-validation): exercise 1 walks it with `dig`.
- [Custom object caching: Hit, RefreshHit, Miss](https://repost.aws/knowledge-center/cloudfront-custom-object-caching): steps 3 and 4.
- [CloudFront 504 troubleshooting](https://repost.aws/knowledge-center/cloudfront-troubleshoot-504-errors): read before Day 6.
- [CloudFront and WAF blog](https://aws.amazon.com/blogs/networking-and-content-delivery/accelerate-and-protect-your-websites-using-amazon-cloudfront-and-aws-waf/), 15 minutes: the question "does the app serve different content for this value?".
- A CloudFront/ACM workshop: the search found no page; check at the [WAF resources page](https://aws.amazon.com/waf/resources/) for Immersion Days.

## Evidence map

| Hop or question | Evidence | Command (read-only) |
|---|---|---|
| Which certificates exist, where, until when? | Region list, `Status`, `NotBefore`/`NotAfter`, `RenewalEligibility` | `./day04/edge-probe.sh certs` |
| Why is validation stuck? | public or private zone, NS match, per certificate: CNAME, TXT clash, appended copy, DNSSEC status | `./day04/edge-probe.sh dns` |
| Is the distribution deployed and what does it use? | `Status`, origin protocol, policy ids per behaviour, viewer certificate | `./day04/edge-probe.sh status` |
| Hit or miss? | `X-Cache`, `Age`, `Cache-Control`, `X-Amz-Cf-Pop`, body `time` | `./day04/edge-probe.sh headers /cache/7 4` |
| What does the origin receive? | `host`, `X-Forwarded-For`, `client_ip` | `./day04/edge-probe.sh echo` |
| Can the ALB be reached around CloudFront? | curl exit code (28 timeout, 7 refused, 6 no DNS) and HTTP code | `./day04/edge-probe.sh direct` |
| Why would an HTTPS origin certificate be rejected? | chain result, names, expiry (local drill, no AWS) | `./day04/tls-drill.sh check nochain` |
| What did the ALB see? | `client:port` and `elb_status_code` in the access log (Day 2 reading) | the Day 2 log-reading steps (S3 prefix `alb/`) |
| Who changed it? | CloudTrail `UpdateDistribution` (events appear after a delay: check) | `aws cloudtrail lookup-events` (Day 1) |

## Lab

Full text, expected output and fixes: [`labs/day04/README.md`](../labs/day04/README.md). Answers: [`labs/day04/SOLUTION.md`](../labs/day04/SOLUTION.md).
Run everything from `aws_devops_sre/operator/labs`. Terraform runs only through `./up.sh` and `./tf.sh`. Minutes are your attention; deploy waits overlap the next step.

### Step 0 - decide: domain or none (2 min)

With `DOMAIN_NAME` empty in `lab.env` you do the **no-domain variant**. With a domain you need a public Route 53 zone you own. Decide **before** step 1:
adding `DOMAIN_NAME` after the origin is attached deadlocks the layer (the origin leg moves to HTTPS before the certificate exists). To remove a domain, go back to `origin_mode=none` first (edge README).

### Step 1 - start the slow apply (8 min)

```sh
cd aws_devops_sre/operator/labs
./doctor.sh
./up.sh day4
```

`up.sh` prints the target state: `base`, then `service` with `ingress_mode=cloudfront_prefix_list` (and `cert_arn` from the edge layer when you have a domain), then `edge` with `origin_mode=public_alb`. It asks before each apply, so stay for the three prompts.
With a domain it first applies edge with no origin to create both certificates and **waits for ACM validation** (minutes to hours; 72 h limit): read the concepts and do step 2's `dns` while it waits.
Read each plan; predict resources, replacements and the first slow step. When it ends:

```sh
./tf.sh edge output
./day04/edge-probe.sh wait
```

### Step 2 - certificates: Region, status, dates (6 min)

```sh
./day04/edge-probe.sh certs
```

With a domain, write for each certificate: Region, domain, `Status`, `NotBefore` to `NotAfter` in days (write what you see; 198 is the documented default for certificates issued after 2026-02-18), `InUseBy`, validation state.
Then `./day04/edge-probe.sh dns` and read it as the checklist of exercise 1. Without a domain: both lists say `(none)`; do exercises 1 and 4 on paper and the local TLS drill (step 3b).
Then do **exercises 1 and 4** (8 min together).

### Step 3 - HIT and MISS (10 min)

```sh
./day04/edge-probe.sh status
./day04/edge-probe.sh headers /cache/7 5
./day04/edge-probe.sh headers /nocache 3
```

Predict first, then compare: `X-Cache` values, `Age`, and whether the `time` in the body repeats. Wait 70 seconds and run `headers /cache/7 3` again. Then try another id (`/cache/8`) and `/healthz`.
Write one sentence for each: why `/cache/*` caches, why `/nocache` does not, why `/healthz` does not.

### Step 3b - local TLS drill, no AWS (10 min; required without a domain, optional with one)

An ALB drill with a self-signed certificate is **not possible on this stack**: the edge layer refuses an origin leg that does not match the listener (HTTP 80 without a domain, an ACM certificate on 443 with one),
the ALB security group admits only the CloudFront prefix list so you cannot reach it directly, and CloudFront itself rejects a self-signed origin certificate with a 502
([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html)). So the three ways a certificate is rejected are reproduced **locally** with `openssl`:

```sh
./day04/tls-drill.sh make
./day04/tls-drill.sh check good
./day04/tls-drill.sh check nochain
./day04/tls-drill.sh check short
./day04/tls-drill.sh check good wrong.opslab.test
```

Write what each prints and which CloudFront failure it matches (name not in the certificate, missing intermediate, expiry). The script says which binary it uses: macOS ships LibreSSL as `/usr/bin/openssl`,
whose `s_client` has no `-verify_hostname` (observed on 3.3.6), so the name is compared from `x509 -text`; its `verify` does have `-attime`, which the script uses to judge expiry as if it were two days later. The live socket pair is optional and needs a real OpenSSL: **without Homebrew, skip it; the four `check` runs are enough.** With Homebrew, in **both** terminals:

```sh
brew install openssl@3
export OPENSSL_BIN="$(brew --prefix openssl@3)/bin/openssl"
./day04/tls-drill.sh serve nochain
```

and in the second terminal `./day04/tls-drill.sh client` (`client 18443 app.opslab.test 2` judges the `short` leaf two days ahead). `serve` listens on `127.0.0.1` only and refuses LibreSSL, whose `s_server` documents only `-accept port`. Finish with `./day04/tls-drill.sh clean`.

### Step 4 - the cache-key bug (6 min, then exercise 2)

```sh
./day04/edge-probe.sh headers "/cache/9?lang=en" 2
./day04/edge-probe.sh headers "/cache/9?lang=fr" 2
```

Compare the `time` in the two bodies. Imagine `?lang=` changes the page: what does a visitor asking for `fr` receive? Then do **exercise 2** (12 min of attention; it applies, waits for `Deployed`, retests and reverts).
Start its apply, then do steps 5 and 6 while the distribution deploys, and come back to retest.

### Step 5 - Host and client IP (5 min, then exercise 3)

```sh
./day04/edge-probe.sh echo
./day04/edge-probe.sh echo 203.0.113.99
```

Record `host`, the whole `X-Forwarded-For` and `client_ip` both times. Then **exercise 3** (7 min).

### Step 6 - around CloudFront (3 min)

```sh
./day04/edge-probe.sh direct
```

Expect exit 0 and "no connection" (curl exit 28; with a domain it probes 443). Read the ALB security group's one ingress rule with `aws ec2 describe-security-groups`, and say why your address is not in it.

### Step 7 - fill in the defaults table (3 min)

From `status` output and the layer files, write down: default behaviour policies, `/cache/*` policies, origin protocol and port, viewer certificate type, and the ALB's one prefix-list port.
Without a domain the certificate is `CloudFrontDefaultCertificate: true` and the origin protocol `http-only`.

### Step 8 - blind fault (25 min, no AI)

```sh
./fault.sh random --days 4-4
```

On every draw, also start one redeploy and wait for it to finish (`./day02/svc.sh redeploy`, then `./day02/svc.sh wait 20`; if it clearly will not finish, stop waiting: that is evidence), then send one short burst through the distribution (30 requests, about 10 seconds; there is no web ACL yet, so nothing can block it). The `echo` must print a domain name: if it prints nothing, stop and fix that before the loop.

```sh
D=$(./tf.sh edge output -raw distribution_domain)
echo "$D"
for i in $(seq 1 30); do curl -s -o /dev/null -w '%{http_code} ' "https://$D/burn?ms=300"; done
```

One change was made. Without a domain, faults that need a domain are never chosen, and one named drill is never picked at random. Diagnose from evidence with `edge-probe.sh`, Day 2 access logs and your own commands;
the tool tells you how to keep steady traffic running. Write the first clue, then `./fault.sh restore` and `./fault.sh reveal`.

### No-domain variant (the complete list of differences)

| Topic | With a domain | Without a domain (this lab works fully) |
|---|---|---|
| Viewer URL | `https://<domain>` and the `*.cloudfront.net` name | the `*.cloudfront.net` name only |
| Viewer certificate | ACM, `us-east-1`, SNI only, `TLSv1.2_2021` | default `*.cloudfront.net`; CloudFront forces minimum TLS `TLSv1` |
| Origin leg | HTTPS 443 to `origin.<domain>` | HTTP 80 to the ALB DNS name (CloudFront to ALB is not encrypted; viewer to CloudFront still is) |
| ALB listener and SG port | 443 | 80 |
| ACM validation drills | real records, `edge-probe.sh dns` | paper drill with the exercise data, `certs` shows `(none)`; `dns` refuses |
| Certificate rejection drills | the same local `tls-drill.sh` (an ALB drill is not possible, see step 3b) | required, same script |
| `echo` `host` | `origin.<domain>` | the ALB DNS name |
| `direct` | probes 443 | probes 80 |
| Faults needing a domain | can be chosen | skipped |
| Teardown | edge none, service down, then edge | same order, no certificates to remove |

## Exercises

### Exercise 1 — Stuck validation, in order

A certificate has been `Pending validation` for an hour. Write the checks in order, each with the command, and say what each answer rules out. With a domain, run `edge-probe.sh dns` and match each of its lines to your list: it covers both certificates.
Without one, write them for `app.example.com` with a record `_abc.app.example.com`.

**Hint:** the knowledge-centre page lists five causes; the first question is whether the record is in a public zone the world actually asks (the zone's own NS records against `dig NS`).

**Solution sketch:** (1) is the zone public, and do its NS records equal `dig +short NS <zone>`? When your domain is a subdomain (`lab.example.com` in zone `example.com`) the NS answer comes from the **zone**, not from the subdomain. (2) `dig +short CNAME _abc.<domain>`: empty means absent or misspelled.
(3) `dig +short CNAME _abc.<domain>.<zone>`: an answer means the provider appended the domain twice. (4) `dig +noall +answer TXT _abc.<domain>`: a record of type TXT **owned by that name** (first column) clashes with the CNAME. The CNAME line also appears in that output, and a TXT owned by the CNAME's target is somebody else's name, not a clash: ignore both, and never delete the CNAME. (5) DNSSEC: `dig @8.8.8.8 ... CNAME` gives SERVFAIL but `+cd` works.
ACM re-checks by itself; after 72 hours request a new certificate.

### Exercise 2 — Fix the cache-key bug and prove it

Make `/cache/*` treat `?lang=` as part of the cache key and nothing else. Edit the cache policy in `layers/edge/cloudfront.tf` in your working copy, read `./tf.sh edge plan`, apply, run `./day04/edge-probe.sh wait`, then retest step 4 (`en` and `fr` must now differ).
Then revert (see the sketch) and apply again, and check that a last plan shows no changes.

**Hint:** inside `query_strings_config`, change the behaviour value and add a `query_strings` block with `items`. The four valid behaviour values are in the concepts. Predict whether the plan replaces the policy or updates it, and read the plan before you apply.

**Solution sketch:** `query_string_behavior = "whitelist"` and `query_strings { items = ["lang"] }`. Expect an in-place update of the cache policy (replacement behaviour: check on your plan). After `wait` says Deployed, `?lang=en` and `?lang=fr` give different `time` values and two misses; other query strings still share one object.
Revert from `aws_devops_sre/operator/labs` with `git checkout -- layers/edge/cloudfront.tf` (this also drops **any other** edit you made to that file), then `./tf.sh edge apply` and `./day04/edge-probe.sh wait` again. If you skip the revert the edit stays and the next `up.sh` or `down.sh` applies it.

### Exercise 3 — Forwarded headers: count from the right, and where `Host` goes

(a) `echo 203.0.113.99` printed `X-Forwarded-For` with three entries. On this stack (CloudFront then ALB), how many entries are written by AWS, and which position from the right is the client as CloudFront saw it? Write the rule an app would use, and what it would see if the viewer sent two fake entries.
(b) A multi-site app behind one distribution returns different pages for `a.example.com` and `b.example.com` and must receive the viewer's `Host`: which policy gets `Host`, and what happens to the hit ratio? (c) Another app needs a tracking header at the origin but the page does not change with it: where does it go?
(d) Why does pairing `UseOriginCacheControlHeaders` with `AllViewerExceptHostHeader` not hide `Host` from the origin?

**Hint:** each hop appends at the **end**; "values in the cache key are also sent to the origin" and "the cache policy overrides an origin-request block list".

**Solution sketch:** (a) two entries are AWS-written (the viewer address by CloudFront, the edge address by the ALB), so the client is the **second from the right**; skip the last entry, take the next; with two fake entries sent, they sit further left and stay ignored. Trusting the first entry lets any caller choose their address.
(b) the cache policy (one copy per host, lower hit ratio, correct content). (c) the origin request policy only. (d) that managed cache policy keys `Host`, and the cache policy wins over the block list.

### Exercise 4 — Certificate drills

(a) For `app.example.com` served by CloudFront with its origin at `origin.app.example.com` on an ALB in `ap-southeast-1`: list each certificate, its Region and who uses it. (b) A certificate is issued on 2026-12-01 and in use: when does it expire and when does ACM start renewing?
(c) On day 100 someone deletes the validation CNAME: what happens at renewal time? (d) The same, but the CNAME stays and the certificate is detached from the distribution on day 100. (e) A certificate was imported from a file: what renews it?

**Hint:** 198 days; renewal starts 45 days before expiry; renewal needs the certificate in use **and** the CNAME in place; imported certificates do not auto-renew.

**Solution sketch:** (a) `app.example.com` in `us-east-1` for CloudFront; `origin.app.example.com` in `ap-southeast-1` for the ALB listener. (b) 2026-12-01 plus 198 days is 2027-06-17; renewal begins 45 days earlier, on 2027-05-03. (c) and (d) ACM does not renew: the certificate expires on 2027-06-17
([page](https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html)); restore the record or re-attach before then. (e) You do, by reimporting to the same ARN; CloudFront may then need up to 24 hours to show it.

## Anti-patterns

- **Requesting the CloudFront certificate in the app's Region.** It will not appear for the distribution.
- **Deleting the validation CNAME "because the certificate is issued", or leaving a certificate attached to nothing.** Renewal needs the record and a service that uses the certificate.
- **`CachingOptimized` on a dynamic path.** Min TTL 1 caches responses even when the origin says `no-store`.
- **Keying `Host` or all cookies "to be safe".** One copy per value, and the origin gets the viewer `Host`.
- **Trusting the first `X-Forwarded-For` entry** for rate limits or allow lists.
- **A self-signed certificate on the ALB for CloudFront.** CloudFront rejects it with a 502.
- **Opening the ALB to `0.0.0.0/0` "to test CloudFront".** Use the prefix list; one port.
- **Applying CloudFront changes and testing at once.** Wait for `Deployed` (`edge-probe.sh wait`).
- **Leaving a lab edit in `cloudfront.tf`.** The next `up.sh` applies it.
- **Subscribing the lab distribution to a flat-rate plan.** It then cannot be deleted until the plan is cancelled.

## Try at work (read-only)

Follow your company's policy before running anything in the company account. If allowed, only describe/get/list calls:

```sh
aws cloudfront list-distributions --query 'DistributionList.Items[].[Id,DomainName,Aliases.Items,Status]' --profile WORK_PROFILE
aws cloudfront get-distribution-config --id DISTRIBUTION_ID --query 'DistributionConfig.[DefaultCacheBehavior.CachePolicyId,ViewerCertificate]' --profile WORK_PROFILE
aws cloudfront list-cache-policies --type custom --profile WORK_PROFILE
aws acm list-certificates --region us-east-1 --profile WORK_PROFILE
aws acm describe-certificate --certificate-arn CERT_ARN --region us-east-1 --query 'Certificate.[DomainName,Status,NotAfter,RenewalEligibility,InUseBy]' --profile WORK_PROFILE
```

Questions: which certificates have fewer than 60 days left, and are they validated by DNS? Which behaviours key `Host`, all cookies or all query strings? Do not add the company account to `lab.env`.

## With / without AI

- **Without AI:** the predictions, reading `X-Cache`/`Age` yourself, the first 20 minutes of the blind fault, exercise 1 commands.
- **With AI, after your own attempt:** ask for a review of your cache-policy change, for the meaning of a managed policy id via the AWS Knowledge MCP server ([`../AWS-MCP-GUIDE.md`](../AWS-MCP-GUIDE.md)),
  or for a second opinion on your certificate checklist. Check any value an assistant gives you against the AWS page it names.

## Done when

- [ ] `./up.sh day4` finished, `edge-probe.sh wait` says Deployed, and you can name each part of the plan you read.
- [ ] You wrote Region, status and validity for each certificate (or the paper version without a domain) and answered exercises 1 and 4, including that renewal needs the certificate in use **and** the CNAME.
- [ ] You ran all four `tls-drill.sh check` cases and matched each rejection to a CloudFront failure.
- [ ] You showed Miss then Hit with rising `Age` on `/cache/7`, no caching on `/nocache`, and explained both from the policies.
- [ ] Cache-key fix: you applied the `lang` change, `edge-probe.sh wait` said Deployed, `en` and `fr` gave different `time` values, then you reverted the file, applied again, and `./tf.sh edge plan` shows no changes.
- [ ] You recorded `host`, `X-Forwarded-For` and `client_ip` with and without a fake header, and wrote the count-from-the-right rule (exercise 3).
- [ ] `edge-probe.sh direct` exited 0 with "no connection" and you can say why.
- [ ] The defaults table is filled in from evidence.
- [ ] You solved the blind fault, named the first clue, and `./fault.sh restore` ran.
- [ ] Day 4 predictions are compared with reality (one sentence on the largest miss).

## Spaced review

15 minutes, from memory, before the new material. Answers are in [`RECALL-OPERATOR.md`](../RECALL-OPERATOR.md) (Days 2 and 3); open them only after you wrote yours.

1. **Day 2:** which two access-log fields separate an ALB-generated 502 from a 502 returned by the target? Which Day 2 setting pair (ALB idle timeout, app keep-alive) must be in which order, and why?
2. **Day 3:** what does target tracking do on scale-out versus scale-in, and what changes during a deployment?
3. **Link to today:** CloudFront's origin keep-alive timeout defaults to 5 seconds and its response timeout to 30 seconds
   ([limits](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html)). Which Day 2 failure could a distribution in front of the ALB add, and where would you look first? (Answer for this one: [`SOLUTION.md`](../labs/day04/SOLUTION.md), section "Spaced review, item 3".)

## Teardown

Part of the last 15 minutes. `./down.sh`, then `./verify-teardown.sh --allow-edge`. The distribution and, with a domain, the certificates survive `down.sh` on purpose. `--allow-edge` accepts, in account A, CloudFront distributions, ACM certificates, WAF log groups and the base layer (ECR repository, VPCs).
Cost of leaving them, sourced: ACM public certificates for integrated services are free ([pricing](https://aws.amazon.com/certificate-manager/pricing/)); a **disabled** distribution accrues no charge ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/lambda-edge-how-it-works-tutorial.html));
under pay-as-you-go "you're billed separately for each service based on your actual usage" ([FAQ](https://aws.amazon.com/cloudfront/faqs/)), so an enabled distribution with no traffic has no usage to bill, but I read no page that lists every possible CloudFront charge: check.
A distribution must be disabled before deletion, and one on a flat-rate plan cannot be deleted until the plan is cancelled **and the billing cycle has ended** ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/HowToDeleteDistribution.html)); never subscribe the lab distribution to a plan.
Steps, the full removal and the Route 53 note: [`labs/day04/teardown.md`](../labs/day04/teardown.md). Also run `./day04/tls-drill.sh clean`. Next: [Day 5](day05.md).
