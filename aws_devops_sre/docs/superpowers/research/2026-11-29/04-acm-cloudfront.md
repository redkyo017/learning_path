# Brief 04 - DNS, ACM, CloudFront (Day 4, `edge` layer part 1)

Researched 2026-11-29 through the AWS Knowledge MCP (`search_documentation`, `read_documentation`, `retrieve_skill`) and the hashicorp/aws **6.74.0** provider schema (`terraform providers schema -json`, registry only, no account). Learner: intermediate, ap-southeast-1. Rule: a row without a URL, or a fact marked "check", is not usable as fact in day content.

Skills retrieved: `cloudfront` (SKILL.md, references/protecting-your-origins.md, references/managing-certificates-with-cloudfront.md), `route53` (SKILL.md). The skill files have no page URL of their own; rows that rest on one cite the skill file plus the closest page URL.

## 1. Recommendations

| # | Recommendation | Source |
|---|---|---|
| R1 | Request the ACM certificate that CloudFront serves in **us-east-1** regardless of where the app runs; request the ALB certificate in the **ALB's Region**. A cert in the wrong Region cannot be attached. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-and-https-requirements.html ; https://repost.aws/knowledge-center/elb-ssl-tls-certificate-https |
| R2 | Use DNS validation for a new domain with no live traffic, and leave the validation CNAME in place AND the certificate attached to a service: ACM renews only while both hold. Removing either stops renewal. | https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html ; skill cloudfront/references/managing-certificates-with-cloudfront.md |
| R3 | Put into the cache key only the request values that change the response. Anything else the origin needs goes in an origin request policy (forwarded, not keyed). | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-how-origin-request-policies-and-cache-policies-work-together.html ; https://aws.amazon.com/blogs/networking-and-content-delivery/improve-your-website-performance-with-amazon-cloudfront/ |
| R4 | Prefer managed cache/origin-request policies (by ID) over legacy `forwarded_values`; create a custom cache policy only for a keyed query string/header. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html ; https://repost.aws/knowledge-center/cloudfront-cache-policies |
| R5 | Set the distribution's minimum TLS protocol version to a TLS 1.2+ policy rather than the default. Only possible WITH a custom domain and ACM certificate: with the default `*.cloudfront.net` certificate CloudFront sets the policy to `TLSv1` regardless (see the resolved row in section 7; valid strings listed there from API_ViewerCertificate.html). Do not hard-code a policy string from memory: choose from that list and the "supported protocols and ciphers" page. | skill cloudfront/references/managing-certificates-with-cloudfront.md (Step 3) |
| R6 | A custom domain may be attached to only one CloudFront distribution/tenant at a time; check before adding the alias (`CNAMEAlreadyExists`). | skill cloudfront/references/managing-certificates-with-cloudfront.md ; https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/alternate-domain-names-move.html |
| R7 | DNS cutover to CloudFront is Route 53 work: alias A (and AAAA) record to the distribution, not a CNAME at the apex. | https://repost.aws/knowledge-center/route-53-create-alias-records ; https://aws.amazon.com/route53/faqs/ |

## 2. Real use cases

| Use case | Evidence | Source |
|---|---|---|
| Dynamic app plus cacheable paths on one distribution: default behaviour uncached, a path pattern (here `/cache/*`) cached with a policy that keys nothing extra. | AWS recommends specific behaviours for URLs whose response varies and minimal forwarding in the default behaviour. | https://aws.amazon.com/blogs/networking-and-content-delivery/improve-your-website-performance-with-amazon-cloudfront/ |
| Cache hit-ratio loss from keying too much (a User-Agent header, all cookies). | Each distinct forwarded value creates a separate cached object; use CloudFront-supplied device headers instead of User-Agent. | same blog |
| Domain migrating from another CDN while live. | Use HTTP-based validation (tenants) or import/reuse a cert so DNS is not touched early. Out of scope for the lab, useful as an Anti-pattern/Try-at-work note. | skill cloudfront/references/managing-certificates-with-cloudfront.md |
| Same CNAME validation token reused for a second Region's cert. | "the CNAME validation token works for any AWS Region, you can re-create the same certificate in multiple Regions". Relevant to the two-cert design (us-east-1 + ap-southeast-1). | https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html |

## 3. Mechanics and defaults

### 3.1 ACM

| Fact | Value | Source |
|---|---|---|
| Public cert validity | 198 days for certs issued/renewed from 2026-02-18 (was 395). Existing 395-day certs run until renewal. | https://aws.amazon.com/about-aws/whats-new/2026/02/aws-certificate-manager-updates-default/ |
| Renewal | ACM tries 45 days before expiry (older 398-day certs: 60 days). **Renewal needs the certificate to be IN USE by an integrated service AND the validation CNAME in place** ("ACM automatically renews your certificate as long as the certificate is in use and your CNAME record remains in place"; stopped by removing the certificate from the service or deleting the CNAME; re-read 2026-11-29). | same; https://docs.aws.amazon.com/acm/latest/userguide/gs-acm-request-public.html |
| Future validity | <100 days from 2027-03-15; <47 days from 2029-03-15 (FAQ schedule). | https://aws.amazon.com/certificate-manager/faqs/ |
| Key algorithms | 2048-bit RSA, ECDSA P-256 or P-384 | https://docs.aws.amazon.com/acm/latest/userguide/gs-acm-request-public.html |
| DNS validation timing | ~30 min typical propagation, hours to issue; **times out after 72 h** and a new request is needed | https://aws.amazon.com/blogs/security/easier-certificate-validation-using-dns-with-aws-certificate-manager/ |
| Validation record | CNAME `_<hash>.<domain>` -> `_<hash>.acm-validations.aws.`; wildcard and apex share one record; must be in a **public** hosted zone (private zone cannot prove ownership); ACM re-checks periodically, you cannot trigger it | https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html ; https://repost.aws/knowledge-center/acm-certificate-pending-validation |
| CNAME chain limit | resolution fails if more than 8 CNAMEs are chained | https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html |
| Region rule | CloudFront: us-east-1. ELB: same Region as the LB. A cert is not usable across Regions otherwise. | https://aws.amazon.com/certificate-manager/faqs/ |
| Imported certs | do not auto-renew; ACM-issued do | skill cloudfront/references/managing-certificates-with-cloudfront.md (Security considerations) |
| Self-signed cert as origin cert for CloudFront | **not accepted** (see 3.3) | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html |

### 3.2 Cache key vs origin request (the Day 4 bug)

| Fact | Source |
|---|---|
| An origin request policy can only be used with a cache policy on the same behaviour. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-how-origin-request-policies-and-cache-policies-work-together.html |
| Everything in the cache key is automatically also forwarded to the origin; extra values in the origin request policy are forwarded but **not keyed**. | same |
| Cache policy cannot say "all headers" nor use a header block list. Cache policy allow-list + origin policy None = only the allow-listed values reach the origin. Cache policy overrides an origin-policy block list. | same (matrix) |
| CachingDisabled `4135ea2d-6df8-44a3-9df3-4b5a84be39ad`: TTLs 0/0/0, nothing keyed. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html |
| CachingOptimized `658327ea-f89d-4fab-a63d-7e88639e58f6`: min 1 s, default 86,400 s, max 31,536,000 s; no headers/cookies/query keyed (only normalised Accept-Encoding). **Because min TTL > 0, CloudFront caches even when the origin sends `no-cache`/`no-store`/`private`.** Same warning on CachingOptimizedForUncompressedObjects `b2884449-e4de-46a7-ac36-70bc7f1ddd6d`. | same |
| UseOriginCacheControlHeaders `83da9c7e-98b4-4e11-a168-04f0df8e2c65` (min 0, default 0, max 365 d; keys Host, Origin, X-HTTP-Method*, all cookies, no query string) and `-QueryStrings` `4cc15a8a-d715-48a4-82b8-cc0b614638fe` (also keys all query strings). Default TTL 0 means an object with no Cache-Control is not cached. | same |
| CloudFront honours origin `Cache-Control` only between cache policy min and max TTL; no Cache-Control -> default TTL. | https://aws.amazon.com/blogs/networking-and-content-delivery/accelerate-and-protect-your-websites-using-amazon-cloudfront-and-aws-waf/ |
| Origin request policy `AllViewer` `216adef6-5c7f-47e4-b989-5492eafa07d3` forwards all headers incl. viewer Host. `AllViewerExceptHostHeader` `b689b0a8-53d0-40ab-baf2-68738e2966ac` drops viewer Host and CloudFront sets Host to the origin domain name. `HostHeaderOnly` `bf0718e1-ba1e-49d1-88b1-f726733018ae`. `UserAgentRefererHeaders` `acba4595-bd28-49b8-b9fe-13317c0390fa`. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html |
| Evidence of cache state: `X-Cache: Hit from cloudfront`, `RefreshHit from cloudfront`, `Miss from cloudfront`, `Error from cloudfront`; `Age` header; compare `Cache-Control: max-age` with `Age`. | https://repost.aws/knowledge-center/cloudfront-custom-object-caching ; https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html |
| Only GET responses are cached; max cacheable object 50 GB. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html |

Day 4 mapping for the app endpoints (design inference from the rows above, not an AWS statement): `/cache/{id}` sends `max-age=60`, so a policy with min TTL 0 shows HIT for 60 s then MISS/RefreshHit. CAUTION (fix round 1): the managed UseOriginCacheControlHeaders policy keys Host and ALL cookies (row above), and everything in the cache key is also sent to the origin; with a cache-policy allow list or "All" cookies, the cache policy OVERRIDES an origin-request block list (policy interaction table, https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-how-origin-request-policies-and-cache-policies-work-together.html: "The cache policy allow list overrides the origin request policy block list"). So pairing it with AllViewerExceptHostHeader does NOT stop the viewer Host reaching the origin, and the Host + cookies fragment the cache (one object per Host/cookie set) and make `/cache/{id}` HIT rates look wrong. For `/cache/{id}` prefer a CUSTOM cache policy (min TTL 0, default 0 or 60, no headers/cookies/query strings in the key; or only the query strings the lab needs) plus an origin request policy that adds nothing, so Host at the origin is the origin's own domain; or use UseOriginCacheControlHeaders knowingly and accept viewer Host at the origin (then the cert/Host rules in section 4 apply to the viewer's name). CachingOptimized would also hold `/nocache` for >= 1 s because of min TTL 1; use CachingDisabled for `/nocache`, `/healthz`, `/readyz`, `/burn`, `/slow`, `/echo`.

### 3.3 Host header and certificate to an HTTPS custom origin (question settled)

| Fact | Source |
|---|---|
| Origin protocol policy values: `http-only`, `match-viewer`, `https-only` (VPC-origin API enumerates exactly these; custom origin uses the same names in the console: HTTP Only / Match Viewer / HTTPS Only). `match-viewer` only if viewer policy is redirect-to-https or https-only. | https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_VpcOriginEndpointConfig.html ; https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html |
| The certificate the origin returns must contain **either the origin domain name (the `DomainName` of the origin) or, if the behaviour forwards the Host header, the Host header's domain**. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html |
| ELB origin may use an ACM cert (public or imported); non-ELB origins need a cert from a Mozilla-listed CA. **Self-signed is rejected.** | same |
| Expired, invalid, self-signed, wrong-order chain or missing intermediate: CloudFront drops the TCP connection and returns **502** with `X-Cache: Error from cloudfront`. | same |
| If Host is not forwarded, CloudFront puts the origin domain name in Host (stated for `AllViewerExceptHostHeader`). | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html |
| Consequence for the lab (inference): an ALB DNS name (`*.elb.amazonaws.com`) never matches an ACM public cert, so HTTPS CloudFront -> ALB needs a custom domain used as the origin domain (the cross-account VPC-origin walkthrough does exactly this). The imported self-signed ALB cert is for direct-to-ALB TLS drills only and can never be a CloudFront origin cert. | https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-cross-account-support-for-amazon-cloudfront-virtual-private-cloud-vpc-origins/ |

### 3.4 No-domain variant (HTTP-only origin) (question settled)

| Fact | Source |
|---|---|
| Viewer side without a domain: CloudFront default certificate (`*.cloudfront.net`): provider arg `viewer_certificate.cloudfront_default_certificate = true`. | schema 6.74.0 (aws_cloudfront_distribution.viewer_certificate) |
| Origin side: `origin_protocol_policy = "http-only"` on a custom origin pointing at the ALB DNS name, port 80. The policy value set is documented for VPC origins above; the same three names are used by `custom_origin_config` in the schema. | schema 6.74.0; https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_VpcOriginEndpointConfig.html |
| Viewer-to-CloudFront TLS stays HTTPS (viewer protocol policy); only CloudFront -> origin is HTTP. `viewer_protocol_policy` values (resolved in fix round 1 from the CloudFront API reference, not the provider docs): `allow-all`, `redirect-to-https` (301 for GET/HEAD, 307 for other methods on HTTP/1.1+, 403 below HTTP/1.1), `https-only` (403 on HTTP). Terraform's argument takes the same strings (the provider's own enum list was not read: check on validate). https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_DefaultCacheBehavior.html ; https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-viewers-to-cloudfront.html | schema 6.74.0 |
| Custom viewer certificate (needs a domain; ACM cert in us-east-1): `viewer_certificate { acm_certificate_arn = <us-east-1 cert>, ssl_support_method = "sni-only", minimum_protocol_version = "TLSv1.2_2021" }` with `cloudfront_default_certificate` false/omitted. API facts: ACM and IAM are the two cert locations (ACM recommended, only us-east-1 supported); with an ACM ARN you MUST also give `MinimumProtocolVersion` and `SSLSupportMethod`. `SSLSupportMethod` values `sni-only` (recommended) | `vip` (extra monthly charge, not recommended) | `static-ip` (only if CloudFront enabled it for you). `MinimumProtocolVersion` valid values: `SSLv3 | TLSv1 | TLSv1_2016 | TLSv1.1_2016 | TLSv1.2_2018 | TLSv1.2_2019 | TLSv1.2_2021 | TLSv1.3_2025 | TLSv1.2_2025`; with sni-only it must be `TLSv1` or higher. `TLSv1.2_2021` is the lab choice (inference: highest listed value that is not the 2025 additions, whose cipher sets were not read: check the Security Policy page before changing). Argument names `acm_certificate_arn`, `ssl_support_method`, `minimum_protocol_version` are from the API field names mapped to snake_case: check against the 6.74.0 schema dump when writing the layer. https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_ViewerCertificate.html | API reference |
| Whether the minimum TLS version can be tuned with the default `*.cloudfront.net` certificate: NO. RESOLVED in fix round 1 (the earlier duplicate "unresolved" row was removed in round 2): "If the distribution uses the CloudFront domain name ... (you set `CloudFrontDefaultCertificate` to `true`), CloudFront automatically sets the security policy to `TLSv1` regardless of the value that you set here." (so without a domain the floor is TLSv1; a custom domain + ACM cert is needed to raise it). | https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_ViewerCertificate.html |

### 3.5 Origin timeouts (for the keep-alive vs idle drill, cross-ref brief 02)

| Fact | Source |
|---|---|
| Origin read (response) timeout: min 1 s, max 120 s, default 30 s. Keep-alive timeout: 1-300 s, default 5 s (custom and VPC origins). Connection attempts 1-3, connection timeout 1-10 s. | https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_VpcOriginConfig.html ; https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html |

## 4. Quotas and limits

| Quota | Default | Source |
|---|---|---|
| Distributions per account | 500 | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html |
| Cache behaviours / origins / CNAMEs per distribution | 75 / 100 / 100 | same |
| Cache policies per account | 20 (adjustable); cookies per cache policy 10 | https://docs.aws.amazon.com/general/latest/gr/cf_region.html |
| Distributions chained in front of one another | 2 (more -> 403) | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cloudfront-limits.html |
| Response timeout 1-120 s; keep-alive 1-300 s | see 3.5 | same |
| ACM certificates per account / per Region | Read in fix round 1 (search chunk): 2,500 certificates (expired/revoked still count), 5,000 per year, 2,500 imported, 10 domain names per certificate (adjustable to 100). Per-Region (page: quotas apply per Region and account, chunk not explicit: check). | https://docs.aws.amazon.com/acm/latest/userguide/acm-limits.html |

## 5. Failure modes -> evidence -> fix

| Symptom | Evidence to collect | Cause and fix | Source |
|---|---|---|---|
| Cert will not attach to the distribution | `aws acm list-certificates --region us-east-1` (read-only) does not show it | Requested in the app Region. Request in us-east-1. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-and-https-requirements.html |
| Cert stuck `Pending validation` | `dig +short <_name>.<domain>` empty; `dig NS <domain>` shows the zone you edited is not the delegated one; `dig +short <name>.<domain>.<domain>` returns the value (appended domain); TXT and CNAME both at the name; DNSSEC SERVFAIL (`dig @8.8.8.8 ... +cd`) | Record in the wrong/private zone, duplicated domain suffix, TXT clash, broken DNSSEC. Fix record; ACM rechecks on its own; after 72 h request a new cert. | https://repost.aws/knowledge-center/acm-certificate-pending-validation |
| Validation works then renewal fails later | CNAME removed | Restore the CNAME; keep it while the cert is in use. | https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html |
| `CNAMEAlreadyExists` on alias | Another distribution/tenant has the name | Move the alternate domain first. | skill cloudfront/references/managing-certificates-with-cloudfront.md ; https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/alternate-domain-names-move.html |
| 502, `X-Cache: Error from cloudfront`, HTTPS origin | `curl -sI` shows the header; `openssl s_client -connect <origin>:443 -servername <host>` shows cert names/chain | Self-signed/expired/wrong name/broken chain. Use ACM cert whose name matches the origin domain or the forwarded Host. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-cloudfront-to-custom-origin.html |
| 504 | origin SG, port, reachability | Origin SG must allow CloudFront (managed prefix list) on the used port; origin must be reachable. | https://repost.aws/knowledge-center/cloudfront-troubleshoot-504-errors |
| Always `Miss from cloudfront`, `Age` absent | Compare two curls; `/echo` shows which headers/cookies/query reach the origin | A cookie/header/query string is in the cache key (or `Cache-Control: private/no-store` with min TTL 0). Move non-varying values to an origin request policy. | https://repost.aws/knowledge-center/cloudfront-custom-object-caching ; https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-how-origin-request-policies-and-cache-policies-work-together.html |
| Cached although origin says `no-store` | `Cache-Control: no-store` yet `X-Cache: Hit` | Cache policy min TTL > 0 (CachingOptimized). Use min TTL 0 policy. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-cache-policies.html |
| Origin receives the CloudFront domain (or the viewer's name) as Host and routes wrongly | `/echo` shows `host` | Host reaches the origin when the behaviour uses AllViewer, OR when the cache policy keys Host (e.g. managed UseOriginCacheControlHeaders): values in the cache key are always forwarded and the cache policy overrides an origin-request block list, so AllViewerExceptHostHeader cannot remove it. Use a cache policy that does not key Host, with AllViewerExceptHostHeader, unless the origin needs the viewer Host. Interaction table: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-how-origin-request-policies-and-cache-policies-work-together.html . | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-origin-request-policies.html |

## 6. Practice (AWS drill, fit, cost)

| Drill | Fit and cost | Source |
|---|---|---|
| Knowledge-centre: pending-validation checklist (dig commands, 5 causes). | Written exercise for the no-domain path; no cost; with a domain, run read-only `dig`. | https://repost.aws/knowledge-center/acm-certificate-pending-validation |
| Knowledge-centre: CloudFront custom object caching (Hit/RefreshHit/Miss reading). | Fits cache HIT/MISS lab; free with the lab distribution. | https://repost.aws/knowledge-center/cloudfront-custom-object-caching |
| Knowledge-centre: CloudFront 504 troubleshooting. | Pair with Day 6 fault; free. | https://repost.aws/knowledge-center/cloudfront-troubleshoot-504-errors |
| Blog: accelerate and protect websites with CloudFront and WAF (policy concepts, cache key question "does the app serve different content for this value?"). | Reading, 15 min. | https://aws.amazon.com/blogs/networking-and-content-delivery/accelerate-and-protect-your-websites-using-amazon-cloudfront-and-aws-waf/ |
| AWS workshop or Immersion Day for CloudFront/ACM | MCP search returned no workshop page: **check** at write time; WAF resources page only points to Immersion Days: https://aws.amazon.com/waf/resources/ | - |

Cost note: CloudFront request/transfer pricing and Route 53 hosted zone fee were not read in this pass: check before stating a figure (the spec's $15 cap budget already covers it as an estimate).

## 7. Terraform notes (provider 6.74.0 schema; names are exact)

| Resource | Arguments (REQ = required) | Notes |
|---|---|---|
| `aws_acm_certificate` | `domain_name`, `validation_method`, `subject_alternative_names` (set), `key_algorithm`, `options{certificate_transparency_logging_preference, export}`, `region`, `tags`; computed `arn`, `domain_validation_options` (set), `status`, `not_after`, `renewal_eligibility` | Use `provider = aws.use1` for the CloudFront cert. `region` attribute also exists on the resource. |
| `aws_acm_certificate_validation` | `certificate_arn` (REQ), `validation_record_fqdns` (set), `timeouts{create}`, `region` | With no domain: do not create it (it waits for validation). |
| `aws_route53_record` / `aws_route53_zone` | present in schema; argument list not dumped: check | Alias to CloudFront: distribution attrs `domain_name` and `hosted_zone_id` are computed in schema (use them rather than a literal; AWS example zone ID `Z2FDTNDATAQYW2` appears at https://docs.aws.amazon.com/aws-sdk-php/v3/api/api-route53-2013-04-01.html). |
| `aws_cloudfront_distribution` | REQ `enabled`, `default_cache_behavior{allowed_methods, cached_methods, target_origin_id, viewer_protocol_policy}`, `origin{domain_name, origin_id}` (set, min 1), `restrictions{geo_restriction{restriction_type}}`, `viewer_certificate{}` (list, min 1). Optional: `aliases`, `comment`, `default_root_object`, `http_version`, `is_ipv6_enabled`, `price_class`, `retain_on_delete`, `wait_for_deployment`, `web_acl_id`, `staging`, `tags`. Behaviour: `cache_policy_id`, `origin_request_policy_id`, `response_headers_policy_id`, `compress`, `min_ttl/default_ttl/max_ttl`, legacy `forwarded_values{query_string REQ, headers, query_string_cache_keys, cookies{forward REQ}}`. `ordered_cache_behavior` = same plus `path_pattern` (REQ). Origin: `custom_origin_config{http_port, https_port, origin_protocol_policy, origin_ssl_protocols (all REQ), origin_keepalive_timeout, origin_read_timeout, ip_address_type}`, `vpc_origin_config{vpc_origin_id REQ, origin_keepalive_timeout, origin_read_timeout, owner_account_id}`, `custom_header{name,value}`, `connection_attempts`, `connection_timeout`, `response_completion_timeout`, `origin_path`. `viewer_certificate{acm_certificate_arn, cloudfront_default_certificate, iam_certificate_id, minimum_protocol_version, ssl_support_method}`. | `origin` is a **set**, `ordered_cache_behavior` a **list** (order = evaluation order). Whether `forwarded_values` and `cache_policy_id` conflict in one behaviour: check (schema shows both optional). `ssl_support_method` valid strings: check. Computed: `arn`, `domain_name`, `hosted_zone_id`, `etag`, `status`. |
| `aws_cloudfront_cache_policy` | REQ `name`, `parameters_in_cache_key_and_forwarded_to_origin{cookies_config{cookie_behavior REQ, cookies{items}}, headers_config{header_behavior, headers{items}}, query_strings_config{query_string_behavior REQ, query_strings{items}}, enable_accept_encoding_gzip, enable_accept_encoding_brotli}`; optional `comment`, `default_ttl`, `min_ttl`, `max_ttl` | Valid `*_behavior` strings are not in the schema: check the API doc (CachePolicy*Config) before writing. |
| `aws_cloudfront_origin_request_policy` | REQ `name`, `cookies_config{cookie_behavior REQ, cookies{items}}`, `headers_config{header_behavior, headers{items}}`, `query_strings_config{query_string_behavior REQ, query_strings{items}}`; `comment` | Same note on behaviour strings. |
| data `aws_cloudfront_cache_policy`, `aws_cloudfront_origin_request_policy` | `name` or `id` | Can look up managed policies by name (e.g. `Managed-CachingDisabled`); exact managed names: check. |
| data `aws_ec2_managed_prefix_list` | `name` (opt), `id` (opt), `filter`; computed `entries`, `max_entries` | Used in brief 06. |

Schema gaps worth knowing: `custom_origin_config` has `ip_address_type` and `origin_keepalive_timeout`; the CloudFront API also has `OriginHttpVersion` on VPC origins, which the 6.74.0 `vpc_origin_config` does **not** expose.

## 8. Conflicts and unknowns

| Item | Status |
|---|---|
| Spec cites "validity 198 days since 2026-02-18, auto-renew" | Confirmed by the 2026-02 announcement and the ACM public-certificate page. Renewal at 45 days. No conflict. |
| Same CNAME for two Regions' certs | Page says token works for any Region. In Terraform two certs with the same domain yield identical `domain_validation_options` names, so two `aws_route53_record`s with the same name collide: **inference, check in `terraform plan`** (use `allow_overwrite` or one record set). |
| `*_behavior` enum strings (Terraform enum values, e.g. for custom error handling / origin options) | unresolved: check. Resolved in fix round 1: ACM cert quota, exact min TLS policy strings, viewer_protocol_policy strings, TLS floor with the default CloudFront cert (see rows above) |
| Imported self-signed cert on ALB: reachable by CloudFront? | No (page: self-signed rejected, 502). Only direct-to-ALB drills. |
| CloudFront ordering with keep-alive 5 s default vs ALB idle 60 s | ALB side belongs to brief 02; origin keep-alive default read here. |

## 9. Query log

| Query | Result used |
|---|---|
| retrieve_skill cloudfront (+2 references), route53 | yes |
| ACM DNS validation pending validation troubleshooting | KC page + DNS validation page read in full |
| ACM validity 198 days | what's-new + public cert page |
| ELB/CloudFront cert Region | KC + CloudFront requirements page |
| origin request policy vs cache policy; managed policies | interaction page read in full; managed cache/origin request pages read |
| HTTPS to custom origin | page read in full |
| CloudFront quotas | quotas page + gr/cf_region |
| X-Cache values | KC custom-object-caching |
| Route 53 alias to CloudFront | KC + FAQ + SDK example |
| VPC origin API objects | API_VpcOriginEndpointConfig, API_VpcOriginConfig read |
| workshop search (x2) | no CloudFront/ACM workshop page returned |
| Schema dump | `terraform providers schema -json` against 6.74.0 in scratchpad `schema-c` |

## 10. Additions for Day 4 content (MCP lookups 2026-11-29, Task 13)

| Fact | Source |
|---|---|
| No `X-Forwarded-For` from the viewer: CloudFront adds one holding the TCP-connection address. With one from the viewer: CloudFront appends the connection address at the END. Load balancers (ELB) append the CloudFront edge server address after that, e.g. `192.0.2.2,192.0.2.199`. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/RequestAndResponseBehaviorCustomOrigin.html |
| `X-Forwarded-For` is a comma-separated list, first entry is the original client as the proxies saw it; "XFF headers can be spoofed"; the ALB's source IP is a CloudFront edge address. | https://repost.aws/knowledge-center/waf-ipset-rules-alb-cloudfront |
| Cache policy `QueryStringBehavior` values: `none`, `whitelist` (only listed names keyed and forwarded), `allExcept`, `all`. With `none`, names listed in an origin request policy are still sent to the origin (not keyed). Terraform argument names `query_string_behavior` and `query_strings { items }` as in section 7 (the strings above are the API's; provider acceptance: check on `plan`). | https://docs.aws.amazon.com/aws-sdk-php/v3/api/api-cloudfront-2020-05-31.html (CachePolicyQueryStringsConfig) |
| Distribution `Status` is `Deployed` only when the information is fully propagated to all edge locations. Typical change propagation "a matter of a few minutes"; invalidations "under two minutes". A hard upper bound for a distribution update: check. | https://docs.aws.amazon.com/sdk-for-cpp/latest/api/aws-cpp-sdk-cloudfront/html/class_aws_1_1_cloud_front_1_1_model_1_1_distribution.html ; https://aws.amazon.com/cloudfront/features/ |
| After an ACM certificate is renewed or reimported, CloudFront processes it asynchronously and can take up to 24 hours to show the change. | https://repost.aws/knowledge-center/acm-certificate-not-appearing-cloudfront |
| A distribution must be disabled before it can be deleted; disabling a distribution that has an alternate domain stops traffic for that name. A distribution on a flat-rate pricing plan cannot be deleted until the plan is cancelled and the billing cycle ends. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/HowToDeleteDistribution.html |
| "A disabled distribution is no longer functional and does not accrue charges." (Lambda@Edge tutorial clean-up page). Whether an enabled distribution with no traffic accrues a charge under pay-as-you-go: no page read says so either way: **check**. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/lambda-edge-how-it-works-tutorial.html |
| Flat-rate plans (Free, Pro, Business, Premium tiers) exist; plans are bought for the billing month and renew until cancelled; pay-as-you-go and flat-rate can be mixed per distribution. The lab uses pay-as-you-go and never subscribes. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/flat-rate-pricing-plan.html ; https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-flat-rate-pricing-plans-with-no-overages/ |
| Route 53 standard hosted zone $0.50 per month (first 25), not prorated, charged at creation and on the first of each month; deleted within 12 hours of creation: no zone charge; public-zone queries still charged. | https://aws.amazon.com/route53/pricing/ ; https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/troubleshooting-billed-twice.html |
| ACM public certificate price, CloudFront request/transfer rates in ap-southeast-1: **check** (not read). | - |
| Date arithmetic used in the day text: issued 2026-12-01 + 198 days = 2027-06-17; renewal attempt starts 45 days before expiry = 2027-05-03. | derived from section 3.1 rows |

### Task 13 fix round 1 additions

| Fact | Source |
|---|---|
| CloudFront always caches the response to **GET and HEAD** (the layer's `cached_methods`); the limits-page wording "only GET" in section 3.2 is superseded. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesCacheBehavior.html |
| ACM: "By default, ACM issues certificates at no cost for use with services integrated with ACM" (ACME and exportable certificates are charged). Replaces the "ACM price: check" row above. | https://aws.amazon.com/certificate-manager/pricing/ |
| Pay-as-you-go CloudFront: "billed separately for each service based on your actual usage". Reading used in the day text: no usage, no usage charge; a full list of other CloudFront charges was not read: check. | https://aws.amazon.com/cloudfront/faqs/ |
| A flat-rate-plan distribution cannot be deleted until the plan is cancelled **and the billing cycle has ended**. | https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/HowToDeleteDistribution.html |
| Local TLS drill: macOS `/usr/bin/openssl` is LibreSSL 3.3.6 (observed 2026-11-29): `x509 -req -days 0` rejected ("too small"), no `-attime`, `s_client` has no `-verify_hostname`, `s_server -accept` takes a port only per its usage text; `x509 -checkend` and `verify -untrusted` work. Not an AWS fact. | observed locally (`openssl version`, usage texts) |
