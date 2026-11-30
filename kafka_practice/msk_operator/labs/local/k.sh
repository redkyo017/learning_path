#!/usr/bin/env bash
# Run a Kafka tool inside the first broker container that is running.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
[ $# -ge 1 ] || { echo "usage: k.sh <kafka-tool.sh> [args...]" >&2; exit 2; }
tool="$1"; shift
for b in ${K_BROKER:-kafka1 kafka2 kafka3}; do
  if [ -n "$(docker compose ps -q --status running "$b" 2>/dev/null)" ]; then
    exec docker compose exec -T "$b" "/opt/kafka/bin/$tool" "$@"
  fi
done
echo "no broker is running: start the lab with lab.sh up" >&2
exit 1
