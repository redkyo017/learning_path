#!/usr/bin/env bash
# Day 4 local TLS drill. No AWS, no account: it makes a throwaway root CA, intermediate CA and leaf certificate
# for the made-up name app.opslab.test under labs/out/day04-tls, then reproduces the three reasons an HTTPS
# origin certificate is rejected: the name is not in the certificate, the chain is incomplete, the certificate expires.
#
#   tls-drill.sh make                     create the files; rerun any time: only missing files are rebuilt
#   tls-drill.sh check CASE [HOSTNAME]    no socket: chain with `openssl verify`, names with `x509 -text`, expiry with `verify -attime`
#                                         CASE: good | nochain | short   (HOSTNAME default app.opslab.test)
#   tls-drill.sh serve CASE [PORT]        foreground s_server on 127.0.0.1 (Ctrl-C ends it). Needs an OpenSSL that takes host:port in -accept
#   tls-drill.sh client [PORT] [HOSTNAME] [DAYS]  s_client against it, trusting only the drill root; exit 0 only for "Verify return code: 0".
#                                         DAYS (OpenSSL only) judges the certificate as if it were DAYS from now (-attime): `client 18443 app.opslab.test 2` rejects the 1-day leaf
#   tls-drill.sh clean                    delete the drill files
# Binary: OPENSSL_BIN, else /usr/bin/openssl. macOS ships LibreSSL there (3.3.x). Observed on 3.3.6: `verify` has -attime, `s_client`
# has no -verify_hostname (so the name is compared from `x509 -text`), and `s_server` documents only `-accept port`. So `serve` refuses a
# binary whose `version` does not start with "OpenSSL" (for example Homebrew's), because only that one is documented to bind to one address.
# The 1-day "short" leaf is made once: if it has expired by the time you rerun `make`, it is rebuilt.
# Nothing here touches your keychain, trust store or network settings. Private keys are throwaway files (mode 600) in the drill folder.
set -u
umask 077
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
OUT=${TLS_DRILL_DIR:-$HERE/../out/day04-tls}
O=${OPENSSL_BIN:-/usr/bin/openssl}
NAME=app.opslab.test

die() { echo "ERROR: $*" >&2; exit 1; }
usage() { sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
case "${1:-}" in -h|--help|'') usage; exit 0 ;; esac
command -v "$O" >/dev/null 2>&1 || [ -x "$O" ] || die "openssl not found ($O). Set OPENSSL_BIN."
cmd=$1; shift

made() { [ -f "$OUT/leaf.pem" ] && [ -f "$OUT/chain.pem" ] && [ -f "$OUT/short.pem" ] && [ -f "$OUT/chain-short.pem" ] && [ -f "$OUT/int.pem" ] || die "run: ./day04/tls-drill.sh make"; }

case "$cmd" in
  make)
    echo "binary: $O ($("$O" version))"
    mkdir -p "$OUT" || die "cannot create $OUT"
    cd "$OUT" || exit 1
    for pair in ca int leaf; do
      if [ -f "$pair.pem" ] && [ ! -f "$pair.key" ]; then die "a key is missing: run clean, then make ($pair.pem exists without $pair.key; a new key would not match the old certificate)"; fi
    done
    [ -f ca.key ] || "$O" genrsa -out ca.key 2048 2>/dev/null || die "genrsa failed"
    [ -f ca.pem ] || "$O" req -x509 -new -key ca.key -days 30 -subj "/CN=opslab drill root" -out ca.pem || die "root failed"
    [ -f int.key ] || "$O" genrsa -out int.key 2048 2>/dev/null || die "genrsa failed"
    if [ ! -f int.pem ]; then
      "$O" req -new -key int.key -subj "/CN=opslab drill intermediate" -out int.csr || die "csr failed"
      printf 'basicConstraints=critical,CA:TRUE\nkeyUsage=keyCertSign,cRLSign\n' > int.ext
      "$O" x509 -req -in int.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 30 -extfile int.ext -out int.pem || die "intermediate failed"
    fi
    [ -f leaf.key ] || "$O" genrsa -out leaf.key 2048 2>/dev/null || die "genrsa failed"
    [ -f leaf.csr ] || "$O" req -new -key leaf.key -subj "/CN=$NAME" -out leaf.csr || die "csr failed"
    [ -f leaf.ext ] || printf 'subjectAltName=DNS:%s\nbasicConstraints=CA:FALSE\n' "$NAME" > leaf.ext
    [ -f leaf.pem ] || "$O" x509 -req -in leaf.csr -CA int.pem -CAkey int.key -CAcreateserial -days 30 -extfile leaf.ext -out leaf.pem || die "leaf failed"
    if [ -f short.pem ] && ! "$O" x509 -in short.pem -noout -checkend 0 >/dev/null; then
      echo "the 1-day leaf has expired: rebuilding it"; rm -f short.pem chain-short.pem
    fi
    [ -f short.pem ] || "$O" x509 -req -in leaf.csr -CA int.pem -CAkey int.key -CAcreateserial -days 1 -extfile leaf.ext -out short.pem || die "short leaf failed"
    [ -f chain.pem ] || cat leaf.pem int.pem > chain.pem
    [ -f chain-short.pem ] || cat short.pem int.pem > chain-short.pem
    echo "OK: files in $OUT (root, intermediate, a 30-day leaf for $NAME, a 1-day leaf)."
    echo "Note: the 30-day certificates and the 1-day leaf are for today. On another day run make again (it rebuilds only the expired 1-day leaf); after 30 days run clean, then make."
    ;;
  check)
    [ $# -ge 1 ] && [ $# -le 2 ] || { usage >&2; exit 2; }
    case "$1" in good|nochain|short) ;; *) die "CASE must be good, nochain or short" ;; esac
    made
    host=${2:-$NAME}
    cd "$OUT" || exit 1
    case "$1" in
      good) leaf=leaf.pem; untrusted=int.pem; presented="leaf + intermediate" ;;
      nochain) leaf=leaf.pem; untrusted=; presented="leaf only (the intermediate is missing)" ;;
      short) leaf=short.pem; untrusted=int.pem; presented="1-day leaf + intermediate" ;;
    esac
    echo "binary: $O ($("$O" version)); server would present: $presented; client connects to: $host"
    bad=0
    vfy() { # vfy [-attime N]: verify the presented leaf against the drill root only
      if [ -n "$untrusted" ]; then "$O" verify -CAfile ca.pem "$@" -untrusted "$untrusted" "$leaf" 2>&1; else "$O" verify -CAfile ca.pem "$@" "$leaf" 2>&1; fi
    }
    echo "== chain (openssl verify, trusting only the drill root, now)"
    res=$(vfy); echo "$res" | sed 's/^/  /'
    case "$res" in *": OK"*) ;; *) bad=1 ;; esac
    echo "== names in the certificate"
    names=$("$O" x509 -in "$leaf" -noout -text | /usr/bin/grep -o 'DNS:[^, ]*' | sed 's/^DNS://')
    echo "$names" | sed 's/^/  /'
    if printf '%s\n' "$names" | /usr/bin/grep -qxF -- "$host"; then echo "  '$host' is listed"; else echo "  '$host' is NOT listed: a client that checks the name rejects this certificate"; bad=1; fi
    echo "== expiry (verify again as if it were 2 days from now: -attime)"
    "$O" x509 -in "$leaf" -noout -enddate | sed 's/^/  /'
    later=$(( $(date +%s) + 172800 ))
    res2=$(vfy -attime "$later")
    case "$res2" in
      *": OK"*) echo "  still valid in 2 days" ;;
      *"has expired"*) echo "  certificate has expired by then (a client in two days rejects it)"; echo "$res2" | sed 's/^/  /'; bad=1 ;;
      *) echo "  a different problem in 2 days: $(printf '%s' "$res2" | tr '\n' ' ')"; [ "$bad" = 1 ] || bad=1 ;;
    esac
    [ "$bad" = 0 ] && echo "RESULT: accepted" || echo "RESULT: rejected (see above)"
    exit "$bad"
    ;;
  serve)
    [ $# -ge 1 ] && [ $# -le 2 ] || { usage >&2; exit 2; }
    case "$1" in good|nochain|short) ;; *) die "CASE must be good, nochain or short" ;; esac
    made
    port=${2:-18443}
    case "$port" in ''|*[!0-9]*) die "PORT must be a number" ;; esac
    case "$("$O" version)" in OpenSSL*) ;; *) die "$O is $("$O" version): its s_server documents only '-accept port' and may listen on every interface. Use 'check', or run these two commands, then rerun: brew install openssl@3 ; export OPENSSL_BIN=\"\$(brew --prefix openssl@3)/bin/openssl\"" ;; esac
    cd "$OUT" || exit 1
    # -cert_chain sends the intermediate after the leaf; without it the server sends the leaf only.
    case "$1" in
      good) set -- -cert leaf.pem -cert_chain int.pem ;;
      nochain) set -- -cert leaf.pem ;;
      short) set -- -cert short.pem -cert_chain int.pem ;;
    esac
    echo "serving on 127.0.0.1:$port with $O; stop with Ctrl-C. In a second terminal: ./day04/tls-drill.sh client $port"
    exec "$O" s_server -accept "127.0.0.1:$port" "$@" -key leaf.key -www
    ;;
  client)
    port=${1:-18443}; host=${2:-$NAME}; days=${3:-}
    case "$port" in ''|*[!0-9]*) die "PORT must be a number" ;; esac
    case "$days" in ''|[0-9]|[0-9][0-9]) ;; *) die "DAYS must be a number of days (0 to 99)" ;; esac
    made
    atopt=
    if [ -n "$days" ]; then
      case "$("$O" version)" in OpenSSL*) atopt=$(( $(date +%s) + days * 86400 )) ;; *) die "DAYS needs an OpenSSL whose s_client has -attime; $O is $("$O" version). Use './day04/tls-drill.sh check short' (verify -attime works there)." ;; esac
    fi
    echo "binary: $O ($("$O" version)); connecting to 127.0.0.1:$port as $host, trusting only the drill root"
    if [ -n "$atopt" ]; then
      res=$(printf '' | "$O" s_client -connect "127.0.0.1:$port" -servername "$host" -CAfile "$OUT/ca.pem" -attime "$atopt" -showcerts 2>&1); crc=$?
    else
      res=$(printf '' | "$O" s_client -connect "127.0.0.1:$port" -servername "$host" -CAfile "$OUT/ca.pem" -showcerts 2>&1); crc=$?
    fi
    printf '%s\n' "$res" | /usr/bin/grep -E 'Verify return code|verify error|Verification|^ *[0-9] s:|^ *i:|^depth=|^Certificate chain|connect:|errno' | sed 's/^/  /'
    code=$(printf '%s\n' "$res" | sed -n 's/.*Verify return code: \([0-9]*\).*/\1/p' | sed -n 1p)
    if [ -z "$code" ]; then echo "FAIL: no TLS handshake result (is './day04/tls-drill.sh serve CASE $port' running in another terminal?)"; exit 2; fi
    echo "(The name is not compared by LibreSSL or old OpenSSL: use './day04/tls-drill.sh check CASE $host'.)"
    if [ "$code" = 0 ]; then echo "RESULT: accepted (verify code 0)"; exit 0; fi
    echo "RESULT: rejected (verify code $code)"; exit 1
    ;;
  clean)
    for f in ca.key ca.pem ca.srl int.key int.csr int.ext int.pem int.srl leaf.key leaf.csr leaf.ext leaf.pem short.pem chain.pem chain-short.pem; do rm -f "$OUT/$f"; done
    rmdir "$OUT" 2>/dev/null || true
    if [ ! -d "$OUT" ]; then echo "OK: removed drill files"; else echo "NOTE: $OUT still holds files you added"; fi
    ;;
  *) usage >&2; exit 2 ;;
esac
