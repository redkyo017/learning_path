# Day 4 lab: DNS, ACM, CloudFront

Read [`../../content/day04.md`](../../content/day04.md) first. Run everything from `aws_devops_sre/operator/labs`. Account B is not needed. A domain is optional.
Time: build and break about 90 minutes, blind fault 25. Needs the image from Day 2 (`./build-push.sh`).

## Files

| File | Purpose | Changes AWS? |
|---|---|---|
| `edge-probe.sh status\|wait\|certs\|dns\|headers PATH [N]\|echo [XFF]\|direct` | read the distribution, certificates, DNS (zone, NS, CNAME, TXT, DNSSEC for both certificates), cache headers, forwarded headers, the ALB around CloudFront | no (describe/get/list, curl, dig) |
| `tls-drill.sh make\|check CASE [HOST]\|serve CASE\|client\|clean` | local openssl drill: name mismatch, missing intermediate, expiry. No AWS | no (files under `labs/out/day04-tls`) |

Everything else is the layers: `./up.sh day4`, `./tf.sh edge ...`, `./fault.sh`.

## Steps (short form; the day file has the questions)

0. Decide domain or none. Set `DOMAIN_NAME` in `lab.env` **now** or leave it empty for the whole day.
1. `./doctor.sh`, `./up.sh day4`, then `./tf.sh edge output` and `./day04/edge-probe.sh wait`. With a domain the first edge apply waits for both certificates to validate (minutes to hours, 72 h limit).
2. `./day04/edge-probe.sh certs` (and `dns` with a domain); exercises 1 and 4.
3. `./day04/edge-probe.sh status`, `headers /cache/7 5`, `headers /nocache 3`, wait 70 s, `headers /cache/7 3`.
3b. `./day04/tls-drill.sh make`, `check good|nochain|short`, `check good wrong.opslab.test` (required without a domain). Optional live pair, only with Homebrew (otherwise skip it): in both terminals `brew install openssl@3` once, then `export OPENSSL_BIN="$(brew --prefix openssl@3)/bin/openssl"`; terminal 1 `./day04/tls-drill.sh serve nochain`, terminal 2 `./day04/tls-drill.sh client`.
4. `headers "/cache/9?lang=en" 2` and `"/cache/9?lang=fr" 2`; then exercise 2 in `layers/edge/cloudfront.tf`: plan, apply, `edge-probe.sh wait`, retest, then `git checkout -- layers/edge/cloudfront.tf` (run from `labs/`; it drops any other edit to the file), apply again and expect a plan with no changes.
5. `echo` and `echo 203.0.113.99`; exercise 3 (count `X-Forwarded-For` from the right).
6. `direct` (exit 0 = no connection; exit 1 = reached or refused; exit 2 = could not tell).
7. Fill in the defaults table.
8. `./fault.sh random --days 4-4`; diagnose; `./fault.sh restore`; `./fault.sh reveal`.

## Expected output shapes (not exact values)

- `headers /cache/7`: first line `HTTP/2 200`; `x-cache: Miss from cloudfront` once, then `Hit from cloudfront` with `age:` growing; `cache-control: public, max-age=60`; the same `time` in the body while hits last.
- `headers /nocache`: `cache-control: no-store`, no `age:`, a new `time` every time. The exact `x-cache` text for an uncacheable path: record what you see.
- `echo`: `host` is the origin domain (the ALB DNS name without a domain, `origin.<domain>` with one), `forwarded_for` has your IP then a CloudFront edge address. With a fake value the fake one comes first.
- `direct`: curl exit 28, code `000`, "OK: no connection" (with a domain it probes 443; a different exit code is reported, not hidden).

## If something fails

| You see | Look at |
|---|---|
| `edge output 'distribution_id' is null` | `./up.sh day4` did not finish; rerun it |
| `up.sh` waits a long time with a domain | ACM validation: `edge-probe.sh certs` and `dns`; the wait is by design |
| `502` or `504` through CloudFront | `edge-probe.sh status` (origin protocol and domain), the ALB listener port, the ALB security group; `x-cache: Error from cloudfront` is the 502 marker |
| `CNAMEAlreadyExists` on apply | the domain is on another distribution; move it first (day file, recommendation 6) |
| `plan` wants to replace the distribution | stop and read which argument; the policy edit in exercise 2 must not do that |
| `COULD NOT READ` | profile lacks a permission; the helper exits 1 on purpose |

Answers: [`SOLUTION.md`](SOLUTION.md). Cleanup: [`teardown.md`](teardown.md).
