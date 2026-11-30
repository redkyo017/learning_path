# Day 4 solutions

Read after you tried. Fault explanations are not here: `./fault.sh reveal` shows the one that was injected.

## Predictions

1. Viewer certificate in `us-east-1`; origin certificate in `ap-southeast-1` (the ALB's Region)
   ([CloudFront requirements](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-and-https-requirements.html)).
2. First request `Miss from cloudfront`, then `Hit from cloudfront`; `Age` counts up from 0 and stays below `max-age=60`; after 60 s the object is stale and the next request is a miss or `RefreshHit`
   ([knowledge centre](https://repost.aws/knowledge-center/cloudfront-custom-object-caching)). Which edge location answers can change `X-Amz-Cf-Pop`: check what you saw.
3. One object: the policy keys no query string, so both requests share a key. An app that translates by `?lang=` would show the first visitor's language to everyone until the entry expires.
4. The origin domain name: the ALB's DNS name without a domain, `origin.<domain>` with one (`AllViewerExceptHostHeader`). `X-Forwarded-For` is your IP, then the CloudFront edge address added by the ALB; the first entry is yours
   unless you sent your own ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/RequestAndResponseBehaviorCustomOrigin.html)).
5. All three. ACM renews "as long as the certificate is in use and your CNAME record remains in place"; you stop renewal by removing the certificate from the service or by deleting the CNAME ([DNS validation](https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html)): (a) and (c) stop it, and (b) imported certificates do not auto-renew.
6. No, not until `Status` is `Deployed` (fully propagated to all edge locations).

## Step 3: reading HIT and MISS

| Path | Behaviour | Expected |
|---|---|---|
| `/cache/N` | `/cache/*`, honour-origin policy, origin sends `max-age=60` | Miss, then Hit with growing `Age` for up to 60 s, same `time` |
| `/nocache`, `/healthz`, `/echo` | default, `CachingDisabled` | never cached; no `Age` |

If `/cache/7` always shows a miss: compare two curls, look at `Cache-Control` and whether anything is in the key. If it is cached although the origin says `no-store`, look for a policy with min TTL above 0
([managed policies](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html)).

## Step 4 and exercise 2: the query-string key

Request `?lang=en` then `?lang=fr` with the shipped policy: same object, same `time`. Query string name and value are not in the key. The change:

```hcl
query_strings_config {
  query_string_behavior = "whitelist"
  query_strings {
    items = ["lang"]
  }
}
```

Plan: expected to be an in-place update of `aws_cloudfront_cache_policy.origin_headers` with the distribution unchanged or redeployed; this is an expectation, not a fact: check on your own plan (the open items list it too). After the apply **and** `./day04/edge-probe.sh wait` saying Deployed: `en` and `fr` are separate cached objects; `?utm=1` still shares the unkeyed object. Revert: `git checkout -- layers/edge/cloudfront.tf` from `labs/` (it also drops other edits to the file), `./tf.sh edge apply`, `wait`, and a last `./tf.sh edge plan` with no changes.
Putting `all` there instead gives one copy per distinct query string, including tracking parameters: the over-keyed mistake.

## Step 5: Host and client IP

| Call | `host` | `forwarded_for` | `client_ip` |
|---|---|---|---|
| plain | origin domain | `<your IP>,<CloudFront edge IP>` | your IP |
| `echo 203.0.113.99` | origin domain | `203.0.113.99,<your IP>,<edge IP>` | `203.0.113.99` (spoofed) |

CloudFront appends the connection address and the ALB appends the edge address, so the **last two** entries are written by AWS infrastructure and the first is whatever the client sent
([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/RequestAndResponseBehaviorCustomOrigin.html), [spoofing note](https://repost.aws/knowledge-center/waf-ipset-rules-alb-cloudfront)).
A real app counts from the right by the number of proxies it trusts. Here two entries are AWS-written (CloudFront appends the viewer address, the ALB appends the edge address), so the client as CloudFront saw it is the **second from the right**: `203.0.113.99,<your IP>,<edge IP>` gives `<your IP>`. Entries to the left of it are the caller's own. With IPv6 enabled on the distribution an entry may look like `2001:db8::1`: count entries, not dots.

## Step 6 and the defaults table

| Item | Value in this layer |
|---|---|
| Default behaviour | `CachingDisabled` + `AllViewerExceptHostHeader`, redirect to HTTPS, all methods |
| `/cache/*` | custom honour-origin cache policy (0 / 0 / 86400, keys nothing) + `AllViewerExceptHostHeader`, GET/HEAD/OPTIONS |
| Origin | no domain: custom origin, `http-only`, ALB DNS name, port 80. Domain: `https-only`, `origin.<domain>`, 443 |
| Viewer certificate | no domain: default `*.cloudfront.net` (min TLS `TLSv1`). Domain: ACM `us-east-1`, SNI, `TLSv1.2_2021` |
| ALB security group | one rule: CloudFront prefix list, port 80 (no domain) or 443 (domain). `direct` times out because your IP is not in the list |

## Exercise answers

1. Checklist with commands: see the day file's solution sketch; the evidence for each item is `edge-probe.sh dns` output (zone public or private, NS match, then per certificate CNAME, TXT, appended copy, DNSSEC). For a subdomain the NS check is on the parent zone.
2. As above.
3. (a) two AWS-written entries; client = second from the right; fake entries sent by the caller stay to its left and are ignored. (b) `Host` in the cache policy (one copy per host; hit ratio drops, content stays correct). (c) the origin request policy. (d) `UseOriginCacheControlHeaders` keys `Host`; keyed values always reach the origin and the cache policy overrides the origin-request block list
   ([interaction page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-how-origin-request-policies-and-cache-policies-work-together.html)).
4. (a) `app.example.com` in `us-east-1` (CloudFront); `origin.app.example.com` in `ap-southeast-1` (ALB listener). (b) expiry 2027-06-17; renewal starts 2027-05-03 while the certificate is in use and the CNAME is in place. (c) and (d) no renewal: it expires 2027-06-17. (e) you reimport.

## Local TLS drill (step 3b)

| Command | Expected | Matches the CloudFront failure |
|---|---|---|
| `check good` | chain OK, name listed, valid in 2 days: RESULT accepted | none |
| `check nochain` | `unable to get local issuer certificate` (error 20): the server sent only the leaf | missing intermediate: connection dropped, 502 `Error from cloudfront` ([page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html)) |
| `check short` | chain OK now; two days ahead (`verify -attime`) `certificate has expired` (error 10) | an expired certificate: same 502 |
| `check good wrong.opslab.test` | chain OK, name NOT listed | origin certificate must contain the origin domain name or the forwarded Host: here neither |

Why not an ALB drill: the edge guard needs HTTP:80 (no domain) or a listener with an ACM certificate (domain), the ALB admits only the CloudFront prefix list, and CloudFront rejects a self-signed origin certificate anyway. The local drill shows the same three rejections without touching AWS.
`/usr/bin/openssl` on macOS is LibreSSL 3.3.6: `verify` has `-attime` (the script uses it), `s_client` has no `-verify_hostname`, `s_server` documents only `-accept port`; the script says which binary it ran.
Live pair, run 2026-11-29 with Homebrew OpenSSL 3.6.4 (`OPENSSL_BIN` set to the Homebrew binary, server on 127.0.0.1:18443): `serve good` + `client` gives `Verify return code: 0 (ok)`, exit 0; `serve nochain` gives `verify error:num=20:unable to get local issuer certificate`, then `Verify return code: 21 (unable to verify the first certificate)`, exit 1;
`serve short` + `client 18443 app.opslab.test 2` gives `Verify return code: 10 (certificate has expired)`, exit 1 (without the days argument the 1-day leaf is still valid today, code 0). `serve good` sends the intermediate with `-cert_chain`; the name is not compared by this client.

## Spaced review, item 3

CloudFront's origin keep-alive (default 5 s, range 1 to 300) and response timeout (default 30 s, range 1 to 120) are in the [limits page](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html). Two things a distribution adds in front of the Day 2 ALB:
(1) a **response timeout** hop: a request that the app takes longer than 30 s to answer (for example `/slow?ms=40000`) can fail at CloudFront with a 5xx while the ALB log shows a slow request; the exact status and `X-Cache` text: check, and try it. Look first at the response status and `X-Cache` from `headers`, then at the ALB access log line for the same time.
(2) the Day 2 keep-alive ordering rule (app keep-alive longer than the ALB idle timeout) now applies to a second connection: CloudFront to ALB. The ALB idle timeout is 60 s, longer than CloudFront's 5 s default, so CloudFront closes first (the safe side); raise the CloudFront value above 60 s and the ALB closes first, which is the Day 2 failure shape one hop earlier. That reasoning is an inference from the numbers: check by experiment.

## Blind fault: method, not content

Which Region, which layer, which hop? Work from the outside in: (1) the status code and `X-Cache` from `headers`; (2) `status` for what the distribution is configured to do; (3) the ALB side with the Day 2 evidence (access log fields, target health);
(4) the security group and listener. Change one thing, retest, then `./fault.sh restore` and `./fault.sh reveal`. Write your first clue next to the reveal.

## Open items (check, record what you saw)

CloudFront accepting `origin-not-configured.invalid` at create time; whether a cache-policy edit is in place or a replacement; the longest distribution update you saw; the exact status when the origin exceeds the 30 s response timeout; the `Verify return code` your OpenSSL prints for `nochain` (21 on OpenSSL 3.6.4, preceded by 20).
