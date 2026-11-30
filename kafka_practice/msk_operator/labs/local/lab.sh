#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
usage() { echo "usage: lab.sh up|up-connect|down|wipe|ps|logs <service>|stop <service>|kill <service>...|start <service>|config" >&2; exit 2; }
dc() { docker compose --profile connect "$@"; }
case "${1:-}" in
  up) docker compose up -d ;;
  up-connect) dc up -d ;;
  down) dc down ;;
  wipe) dc down -v; rm -f data/*.txt ;;
  ps) dc ps -a ;;
  logs) [ $# -eq 2 ] || usage; dc logs --tail 200 "$2" ;;
  stop) [ $# -eq 2 ] || usage; dc stop "$2" ;;
  kill) [ $# -ge 2 ] || usage; shift; dc kill "$@" ;;
  start) [ $# -eq 2 ] || usage; dc start "$2" ;;
  config) dc config ;;
  *) usage ;;
esac
