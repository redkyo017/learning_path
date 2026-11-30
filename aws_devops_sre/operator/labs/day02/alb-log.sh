#!/usr/bin/env bash
# Read ALB access logs from the service layer's log bucket (read-only: list and download, then parse locally).
#
#   alb-log.sh fetch [YYYY/MM/DD]      download that UTC day's log files (default today) into labs/out/alb-logs/
#   alb-log.sh show [STATUS_REGEX]     one line per request: time elb_status target_status times request (optionally only ELB statuses matching, e.g. '^50[234]$')
#   alb-log.sh count                   how many requests per (elb_status, target_status) pair
#
# Columns of `show` (positions in the documented 36-field format): 2 time, 5 target:port, 6 request_processing_time,
# 7 target_processing_time, 8 response_processing_time, 9 elb_status_code, 10 target_status_code, 13 request, 25 error_reason.
# Logs arrive in 5-minute files, a few minutes late: fetch again before you conclude that a request is missing.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: alb-log.sh fetch [YYYY/MM/DD] | show [STATUS_REGEX] | count
fetch downloads the day's .gz files (read-only on AWS); show and count only read local files.
STATUS_REGEX for show is matched against the elb_status column only, for example '^50[234]$' or '^5'.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -ge 1 ] || { usage >&2; exit 2; }
cmd=$1; shift

load_env
lab_clean_env
require_region
require_account A
OUT_DIR=$(lab_out_dir) || exit 1
LOGDIR=$OUT_DIR/alb-logs
mkdir -p "$LOGDIR" || die "cannot create $LOGDIR"

# parse: reads decompressed log lines on stdin; prints tab-separated columns. Quoted fields stay one token.
parse() {
  awk '
    function tokens(s,   n, i, c, q, t) {
      n = 0; t = ""; q = 0
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c == "\"") { q = !q; continue }
        if (c == " " && !q) { if (t != "") { tok[++n] = t; t = "" } ; continue }
        t = t c
      }
      if (t != "") tok[++n] = t
      return n
    }
    { n = tokens($0); if (n < 25) next
      print tok[2] "\t" tok[9] "\t" tok[10] "\t" tok[5] "\t" tok[6] "/" tok[7] "/" tok[8] "\t" tok[13] "\t" tok[25] }'
}

case "$cmd" in
  fetch)
    day=${1:-$(date -u +%Y/%m/%d)}
    case "$day" in [0-9][0-9][0-9][0-9]/[0-9][0-9]/[0-9][0-9]) ;; *) die "date must look like 2026/11/29" ;; esac
    bucket=$(tf_out service alb_logs_bucket) || exit 1
    [ "$bucket" != null ] || die "the service layer is not applied (no alb_logs_bucket)."
    prefix=alb/AWSLogs/$ACCOUNT_A_ID/elasticloadbalancing/$REGION/$day/
    dest=$LOGDIR/$(printf '%s' "$day" | tr '/' '-')
    mkdir -p "$dest" || die "cannot create $dest"
    aws_a s3 sync "s3://$bucket/$prefix" "$dest" --only-show-errors || die "download failed"
    n=$(find "$dest" -type f -name '*.gz' | wc -l | tr -d ' ')
    ok "$n log file(s) in $dest (wait a few minutes and fetch again if you expected more)" ;;
  show)
    pat=${1:-.}
    files=$(find "$LOGDIR" -type f -name '*.gz' | sort)
    [ -n "$files" ] || die "no log files under $LOGDIR: run ./day02/alb-log.sh fetch first"
    printf 'time\telb\ttarget\ttarget:port\treq/tgt/resp seconds\trequest\terror_reason\n'
    printf '%s\n' "$files" | while IFS= read -r f; do gzip -dc "$f"; done | parse | sort | awk -F '\t' -v pat="$pat" '$2 ~ pat' ;;
  count)
    files=$(find "$LOGDIR" -type f -name '*.gz' | sort)
    [ -n "$files" ] || die "no log files under $LOGDIR: run ./day02/alb-log.sh fetch first"
    printf 'count\telb_status\ttarget_status\n'
    printf '%s\n' "$files" | while IFS= read -r f; do gzip -dc "$f"; done | parse | awk -F '\t' '{ c[$2 "\t" $3]++ } END { for (k in c) print c[k] "\t" k }' | sort -k2,2 -k3,3 ;;
  *) usage >&2; exit 2 ;;
esac
