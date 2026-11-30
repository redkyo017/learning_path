#!/usr/bin/env bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
fail=0
check() {
  out=$(bash "$here/plan-gate.sh" <(printf '{"resource_changes":[{"address":"aws_s3_bucket.other","type":"aws_s3_bucket","change":{"actions":["delete"]}},{"address":"module.x.aws_mskconnect_connector.this","type":"aws_mskconnect_connector","change":{"actions":%s}}]}' "$2") 2>&1)
  rc=$?
  if [ "$rc" -ne "$3" ]; then echo "FAIL $1: exit $rc, want $3"; fail=1; return; fi
  if [ "$3" -eq 2 ] && ! printf '%s' "$out" | /usr/bin/grep -q 'module.x.aws_mskconnect_connector.this'; then echo "FAIL $1: name not printed"; fail=1; return; fi
  echo "ok   $1"
}
check create-only '["create"]' 0
check update-only '["update"]' 0
check replace '["delete","create"]' 2
check delete '["delete"]' 2
[ "$fail" -eq 0 ] && echo "all passed"
exit "$fail"
