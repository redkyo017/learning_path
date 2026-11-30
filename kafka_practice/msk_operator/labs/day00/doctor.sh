#!/usr/bin/env bash
# Read-only pre-flight. Prints PASS/FAIL/WARN; changes nothing.
set -u
bad=0
ok()   { echo "PASS  $*"; }
no()   { echo "FAIL  $*"; bad=1; }
warn() { echo "WARN  $*"; }
img="${KAFKA_IMAGE:-apache/kafka:3.9.2}"
if docker info >/dev/null 2>&1; then
  ok "docker daemon answers"
  mem=$(docker info --format '{{.MemTotal}}')
  if [ "$mem" -ge 4000000000 ]; then ok "docker memory $((mem/1000000)) MB"; else warn "docker memory $((mem/1000000)) MB, 4 GB or more is advised"; fi
  if docker image inspect "$img" >/dev/null 2>&1; then
    ok "image $img present"
    if docker run --rm --network none --entrypoint sh "$img" -c 'test -x /opt/kafka/bin/kafka-topics.sh && test -x /opt/kafka/bin/connect-distributed.sh && ls /opt/kafka/libs/connect-file-*.jar' >/dev/null 2>&1
    then ok "kafka scripts and connect-file jar are where the lab expects"
    else no "scripts or connect-file jar not found in $img (FACTS K10): tell the author"; fi
  else no "image $img missing: docker pull $img"; fi
else no "docker daemon not reachable: start Docker Desktop"; fi
if docker compose version >/dev/null 2>&1; then ok "docker compose plugin"; else no "docker compose plugin missing"; fi
if aws --version >/dev/null 2>&1; then ok "aws cli runs"; else no "aws cli does not run (an Intel build on an arm64 Mac fails): reinstall from the AWS pkg"; fi
for t in jq curl; do if command -v "$t" >/dev/null 2>&1; then ok "$t"; else no "$t missing"; fi; done
for p in 18083 18084; do
  if command -v lsof >/dev/null 2>&1 && lsof -nP -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1; then warn "port $p is in use"; else ok "port $p free"; fi
done
exit "$bad"
