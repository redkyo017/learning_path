# Deferred, minor
- Day 2 loop in step g may print a jq error line while a worker rebalances.
- `worker.properties` pins connect-file-3.9.2.jar; changing CONNECT_IMAGE needs that line changed (matters on Day 7).
- `labs/day00` has no README or SOLUTION: steps are inline in the day file.
- Old Day 7 and Day 9 of the 15-day path were not checked for stale facts.

## Phase 2 (2026-11-30)
- Day 1/2: console tools print a WARN per stopped broker (DNS) and an ERROR plus TimeoutException when a consumer reaches --timeout-ms; both are normal, say so once in the lab.
- Day 2: `kafka-consumer-groups.sh --list` also shows `console-consumer-*` groups left by the tool.
- Day 3: jq error text may echo fragments of a malformed response; tags and owner are not read; worker configuration revision is the latest, not the used one.
- Day 6: secret-key regex can be bypassed by an innocent key name; `${` prefix is not validated further.
- Day 4: drill 5 also loses the controller quorum (combined mode), unlike MSK.
