#!/usr/bin/env bash
# Local lab only. Injects Day 4 drills. Reading this file before diagnosing spoils the exercise.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
L="$here/../local"
D="$L/data"
BS=kafka1:9092,kafka2:9092,kafka3:9092
C=http://127.0.0.1:18083
usage() { echo "usage: fault.sh 1|2|3|4|5|clean" >&2; exit 2; }
[ $# -eq 1 ] || usage
proj=$(cd "$L" && docker compose config 2>/dev/null | sed -n 's/^name: *//p' | head -1)
if [ "$proj" != "msk-operator" ] || [ "${COMPOSE_PROJECT_NAME:-msk-operator}" != "msk-operator" ]; then
  echo "refused: docker compose project is not msk-operator" >&2
  exit 1
fi
k() { "$L/k.sh" "$@"; }
topic() { k kafka-topics.sh --bootstrap-server "$BS" --create --if-not-exists --topic "$1" --partitions "$2" --replication-factor 3 > /dev/null; }
put() { local t="$1"; shift; k kafka-console-producer.sh --bootstrap-server "$BS" --topic "$t" "$@" > /dev/null; }
need_connect() {
  curl -sS -f -o /dev/null "$C/" 2> /dev/null || { echo "connect1 is not answering on 127.0.0.1:18083: run labs/local/lab.sh up-connect" >&2; exit 1; }
}
sink() {
  curl -sS -f -X PUT -H 'Content-Type: application/json' "$C/connectors/$1/config" -d "$2" > /dev/null
}
case "$1" in
  1)
    topic d4-hot 3
    seq 1 30 | awk '{print "k" $1 ":seed" $1}' | put d4-hot --property parse.key=true --property key.separator=:
    k kafka-console-consumer.sh --bootstrap-server "$BS" --topic d4-hot --group d4-hot-app --from-beginning --max-messages 30 --timeout-ms 30000 > /dev/null 2>&1 || true
    seq 1 3000 | awk '{print "tenant-42:order" $1}' | put d4-hot --property parse.key=true --property key.separator=:
    ;;
  2)
    need_connect
    topic d4-single 1
    sink d4-single-sink '{"connector.class":"FileStreamSink","tasks.max":"4","topics":"d4-single","file":"/lab/data/d4-single.txt"}'
    seq 1 2000 | put d4-single
    ;;
  3)
    need_connect
    topic d4-orders 3
    sink d4-missing-sink '{"connector.class":"FileStreamSink","tasks.max":"1","topics":"d4-ordrs","file":"/lab/data/d4-orders.txt"}'
    seq 1 200 | put d4-orders
    ;;
  4)
    need_connect
    topic d4-json 1
    topic d4-json-dlq 1
    sink d4-json-sink '{"connector.class":"FileStreamSink","tasks.max":"1","topics":"d4-json","file":"/lab/data/d4-json.txt","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false","errors.tolerance":"all","errors.log.enable":"true","errors.deadletterqueue.topic.name":"d4-json-dlq","errors.deadletterqueue.topic.replication.factor":"3","errors.deadletterqueue.context.headers.enable":"true"}'
    seq 1 600 | awk '{ if ($1 % 2) printf "{\"id\":%d}\n", $1; else printf "id=%d;status=ok\n", $1 }' | put d4-json
    ;;
  5)
    topic d4-roll 3
    K_BROKER=kafka1 "$L/k.sh" kafka-producer-perf-test.sh --topic d4-roll --num-records 800 --record-size 100 --throughput 20 --producer-props bootstrap.servers="$BS" acks=all linger.ms=0 delivery.timeout.ms=3000 request.timeout.ms=2000 > "$D/d4-perf.log" 2>&1 &
    pid=$!
    sleep 6
    "$L/lab.sh" stop kafka2
    sleep 8
    "$L/lab.sh" stop kafka3
    "$L/lab.sh" start kafka2
    sleep 15
    "$L/lab.sh" start kafka3
    wait "$pid" || true
    ;;
  clean)
    if curl -sS -f -o /dev/null "$C/" 2> /dev/null; then
      for c in $(curl -sS "$C/connectors" | jq -r '.[]' | /usr/bin/grep '^d4-' || true); do
        curl -sS -X DELETE "$C/connectors/$c" > /dev/null
      done
    fi
    for b in kafka1 kafka2 kafka3; do "$L/lab.sh" start "$b" > /dev/null 2>&1 || true; done
    sleep 15
    for g in $(k kafka-consumer-groups.sh --bootstrap-server "$BS" --list | /usr/bin/grep -E '^(d4-|connect-d4-)' || true); do
      k kafka-consumer-groups.sh --bootstrap-server "$BS" --delete --group "$g" > /dev/null 2>&1 || true
    done
    for t in $(k kafka-topics.sh --bootstrap-server "$BS" --list | /usr/bin/grep '^d4-' || true); do
      k kafka-topics.sh --bootstrap-server "$BS" --delete --topic "$t" > /dev/null 2>&1 || true
    done
    rm -f "$D"/d4-*
    echo "clean: d4 connectors, groups, topics and files removed; brokers started"
    exit 0
    ;;
  *) usage ;;
esac
echo "fault $1 injected"
