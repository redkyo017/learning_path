#!/usr/bin/env bash
# Usage: tryscan.sh < try-at-work-section.md
# Clean: prints exactly "TRYSCAN-OK <lines read>" (from awk END) and exits 0. The caller must require BOTH, so a missing or broken scanner
# can never look like a clean section. Offences: one "[reason: text]" per line on stdout, exit 1, no sentinel.
# Ruling R51: the "Try at work (read-only)" section is linted as an allow-list that FAILS CLOSED. It is a lint for honest
# authors, not a shell parser: anything it does not recognise is rejected.
#
#  * Commands live only in column-0 ```sh or ```zsh fences. Column-0 ```json, ```text and ```hcl fences are data and not parsed. Any other
#    line with ``` or ~~~ (bash, SH, info strings, unlabelled, 4+ backticks, tilde, indented, quoted) is an error. A fence closes by the
#    CommonMark rule (3+ backticks, up to 3 spaces before, nothing after); an unclosed fence is an error.
#  * Indented blocks, blockquotes and HTML pre/code blocks may not hold an aws or curl command.
#  * Inline code that is an aws or curl command passes the same checks as a command line. Bare names (`aws`, `aws ecs`, `curl -I`) are fine.
#    Outside code, "aws something" or "curl something" is rejected (write AWS, or use inline code); so is a paragraph that holds the word
#    aws and a mutating verb (delete-role, put-..., s3 rm, ...), even in a "Never run ..." sentence (reword it).
#  * In a command fence every logical line (backslash continuations joined) is one of:
#      blank or comment | VAR=plainvalue | VAR=$(aws ...read...) | export AWS_PROFILE=NAME | command -v aws | aws --version |
#      aws configure list | aws [global flags] SERVICE READ-VERB ... [| grep|jq|head|tail|sort|uniq|wc|column|less ...] |
#      dig ... | nslookup ... | curl -I/-sI URL (no -X, -d, --data, --json, -o) | openssl s_client -connect HOST:PORT
#    Read verbs: describe- get- list- search- lookup- head- batch-get- filter-log-events, and s3 ls, minus the reads that return
#    credentials (get-...token, get-api-key(s), access-details, parameter-history, credential, secret, password, ...).
#    Rejected anywhere: ; & > < backticks and $( outside single quotes (a JMESPath `literal` inside '...' is inert) and outside VAR=$(aws ...), unbalanced quotes, if/while/until/for/do/eval/xargs/bash/sh/
#    env/sudo..., indented commands, and the words secret, password, credential, presign, get-object, get-session-token,
#    get-item, receive-message, --with-decryption (--no-with-decryption is fine), s3 cp/mv/rm/sync, --cli-input-*, --force, --delete, --recursive,
#    --endpoint-url, a quoted option ("-o"), and -o, -O, -f, --output, --compress-program on a pipe filter. Control characters are rejected.
set -u
set -o pipefail
export LC_ALL=C
# NUL becomes \001 so that awk sees it (and rejects it) instead of cutting the line short
tr '\000' '\001' | awk '
function bad(why, txt) { out = out "[" why ": " substr(txt, 1, 90) "]\n"; nbad++ }
function has_aws_word(s) { return s ~ /(^|[^A-Za-z0-9_:.-])aws([^A-Za-z0-9_:-]|$)/ }
function dequote(s) { gsub(/["\047]/, "", s); return s }
function has_cmd(s) { return has_aws_word(s) || s ~ /(^|[^A-Za-z0-9_.-])curl([[:space:]]|$)/ }
# inline code: an aws or curl command must pass the fence rules; a bare name does not count
function check_span(s,   d) {
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
  d = dequote(s)
  if (d ~ /\|[[:space:]]*([^[:space:]]*\/)?(ba|z|da|k)?sh([[:space:]]|$)/) { bad("inline code pipes to a shell", s); return }
  if (s ~ /^aws([[:space:]]+[a-z0-9-]+)?$/ && s !~ /^aws[[:space:]]+(configure|login|logout)$/) return
  if (s ~ /^curl([[:space:]]+-s?I)?$/) return
  if (d ~ /(^|[^A-Za-z0-9_:.-])aws[[:space:]]/ || d ~ /(^|[^A-Za-z0-9_.-])curl[[:space:]]/) check_cmd(s)
}
function check_spans(t,   rest, n, run, body, k, out2) {   # returns t with its code spans replaced by SPAN
  out2 = ""
  while (match(t, /`+/)) {
    n = RLENGTH; run = substr(t, RSTART, n); out2 = out2 substr(t, 1, RSTART - 1); rest = substr(t, RSTART + n)
    body = ""; k = 0
    while (match(rest, /`+/)) {
      body = body substr(rest, 1, RSTART - 1)
      if (RLENGTH == n) { k = 1; rest = substr(rest, RSTART + RLENGTH); break }
      body = body substr(rest, RSTART, RLENGTH); rest = substr(rest, RSTART + RLENGTH)
    }
    if (!k) { bad("unmatched backtick", run substr(t, 1, 60)); return out2 " " body rest }
    check_span(body); out2 = out2 "SPAN"; t = rest
  }
  return out2 t
}
function para_flush(   t, p) {
  if (para == "") return
  t = para; para = ""
  p = check_spans(t); gsub(/[*_"\047]/, "", p)
  if (p ~ /(^|[^A-Za-z0-9_:.-])aws[[:space:]]+[^[:space:]]/ || p ~ /(^|[^A-Za-z0-9_.-])curl[[:space:]]+(-|http)/) bad("aws or curl command outside inline code (write AWS, or use inline code)", t)
  if (has_aws_word(t)) {
    if (t ~ /(^|[^A-Za-z0-9-])(create|delete|put|update|modify|terminate|attach|detach|register|deregister|invoke|publish|associate|disassociate|revoke|authorize|enable|disable|start|stop|reboot|restore|import|upload|send|tag|untag|reset|apply|execute|assume|run|cancel)-[a-z0-9-]+/ \
        || t ~ /(^|[[:space:]`])aws[[:space:]]+s3[[:space:]]+(cp|mv|rm|sync|rb|mb|presign)([^A-Za-z0-9-]|$)/ \
        || t ~ /secret-value|get-session-token|get-object|get-login-password|--with-decryption/)
      bad("prose names a mutating or secret-reading aws call (reword it, do not quote it)", t)
  }
  if (t ~ /(^|[^A-Za-z0-9-])curl[[:space:]]/ && t ~ /(^|[[:space:]])(-X|--request|-d|--data[a-z-]*|--json)([[:space:]=]|$)/) bad("prose shows a mutating curl", t)
  if (t ~ /`(rm|mv|sudo|chmod|kill)[[:space:]]/) bad("prose shows a destructive command", t)
}
# one left-to-right pass: each quoted string becomes Q and an unquoted " #" comment ends the line. Sets qerr when a quote does not close, a
# double-quoted string holds a backtick, a $( or a backslash, or a quoted string starts with "-" (a quoted option).
function strip_quotes(s,   i, c, r, e, body) {
  r = ""; qerr = ""; i = 1
  while (i <= length(s)) {
    c = substr(s, i, 1)
    if (c == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[[:space:]]/)) break
    if (c != "\"" && c != "\047") { r = r c; i++; continue }
    e = index(substr(s, i + 1), c)
    if (!e) { qerr = "unbalanced quote"; return r }
    body = substr(s, i + 1, e - 1)
    if (c == "\"" && (body ~ /[`\\]/ || index(body, "$("))) qerr = "backtick, $( or backslash inside double quotes"
    if (body ~ /^-/) qerr = "quoted option"
    r = r "Q"; i += e + 1
  }
  return r
}
function check_aws(seg, raw,   n, t, j, np, tok, svc, verb) {
  n = split(seg, t, /[[:space:]]+/)
  if (t[1] != "aws") { bad("not an aws command", raw); return }
  np = 0; j = 2
  while (j <= n && np < 2) {
    tok = t[j]
    if (tok == "") { j++; continue }
    if (tok ~ /^-/) {
      if (tok ~ /^--endpoint/) { bad("--endpoint-url", raw); return }
      if (tok ~ /^--(profile|region|output|query|cli-read-timeout|cli-connect-timeout|color|ca-bundle|cli-binary-format)$/) j++
      j++; continue
    }
    np++; if (np == 1) svc = tok; else verb = tok; j++
  }
  if (np < 2) { bad("aws call without service and verb", raw); return }
  if (verb ~ /^get-.*token|^get-api-keys?$|^get-login|access-details|parameter-history|credential/) { bad("aws " svc " " verb " returns credentials", raw); return }
  if (!(verb ~ /^(describe|get|list|search|lookup|head|batch-get)-/ || verb == "filter-log-events" || (svc == "s3" && verb == "ls"))) { bad("aws " svc " " verb " is not a read verb", raw); return }
}
function check_curl(seg, raw,   n, t, j, sawI, url) {
  n = split(seg, t, /[[:space:]]+/); sawI = 0; url = ""
  for (j = 2; j <= n; j++) {
    if (t[j] == "") continue
    if (t[j] ~ /^-[sSkLI]+$/) { if (t[j] ~ /I/) sawI = 1; continue }
    if (t[j] == "--head") { sawI = 1; continue }
    if (t[j] == "-H") { j++; if (t[j] != "Q") { bad("curl -H needs a quoted header", raw); return } continue }
    if (t[j] ~ /^https?:\/\/[A-Za-z0-9_.:\/%?=+@,-]+$/ && url == "") { url = t[j]; continue }
    bad("curl: only -I/-sI (and -s -S -k -L -H) with one URL is allowed", raw); return
  }
  if (!sawI || url == "") bad("curl must be a HEAD request (-I) with one URL", raw)
}
function check_openssl(seg, raw,   n, t, j) {
  n = split(seg, t, /[[:space:]]+/)
  if (t[2] != "s_client") { bad("openssl: only s_client", raw); return }
  for (j = 3; j <= n; j++) {
    if (t[j] == "") continue
    if (t[j] ~ /^-(showcerts|brief|verify_return_error)$/) continue
    if (t[j] ~ /^-(connect|servername|verify_hostname|CAfile)$/) { j++; if (t[j] !~ /^[A-Za-z0-9_.:\/-]+$/) { bad("openssl: bad value", raw); return } continue }
    bad("openssl: option not allowed", raw); return
  }
}
function check_filter(seg, raw,   n, t, j) {
  n = split(seg, t, /[[:space:]]+/)
  for (j = 2; j <= n; j++) {
    if (t[j] ~ /^-[A-Za-z0-9]*[ofO]/ || t[j] ~ /^--(o|f|compress)/) { bad("pipe filter option that reads or writes a file: " t[j], raw); return }
    if (t[1] == "uniq" && t[j] !~ /^-./) { bad("uniq takes no file here", raw); return }
  }
}
function check_cmd(l,   s, m, segs, q, first, inner, raw) {
  raw = l
  if (l ~ /^[[:space:]]*$/ || l ~ /^#/) return
  if (l ~ /^[[:space:]]/) { bad("indented command line", raw); return }
  if (l ~ /^[A-Za-z_][A-Za-z0-9_]*=\$\(aws [^`;&<>]*\)$/) {
    inner = l; sub(/^[A-Za-z_][A-Za-z0-9_]*=\$\(/, "", inner); sub(/\)$/, "", inner)
    check_cmd_inner(inner, raw); return
  }
  if (l ~ /^[A-Za-z_][A-Za-z0-9_]*=[A-Za-z0-9_.\/:@%+,=-]*$/) return
  if (l ~ /^export AWS_PROFILE=[A-Za-z0-9_.@-]+$/) return
  if (l == "command -v aws" || l == "aws --version" || l == "aws configure list") return
  check_cmd_inner(l, raw)
}
function check_cmd_inner(l, raw,   s, m, segs, q, first, tok, d, seg) {
  d = dequote(l)   # words and flags are tested with quotes removed
  if (d ~ /(secret|password|credential|presign|get-object|get-session-token|get-item|batch-get-item|get-records|receive-message)/) { bad("secret, object or credential read", raw); return }
  if (d ~ /(^|[[:space:]])--with/) { bad("--with-decryption", raw); return }
  if (d ~ /--(cli-input|force|delete|recursive|no-dry-run|yes|endpoint)/) { bad("write flag, --cli-input-* or --endpoint-url", raw); return }
  if (d ~ /(^|[[:space:]])aws[[:space:]]+s3[[:space:]]+(cp|mv|rm|sync|rb|mb)([[:space:]]|$)/) { bad("s3 write or copy", raw); return }
  s = strip_quotes(l)
  if (qerr != "") { bad(qerr, raw); return }
  if (s ~ /(^|[[:space:]])-[A-Za-z-]*Q/) { bad("quoted option", raw); return }
  if (s ~ /[;&<>`\\(){}]/ || s ~ /\$\(/) { bad("shell syntax that is not allowed (; & < > ` ( ) { } $( \\)", raw); return }
  m = split(s, segs, /\|/)
  for (q = 1; q <= m; q++) {
    seg = segs[q]; sub(/^[[:space:]]+/, "", seg); sub(/[[:space:]]+$/, "", seg)
    if (seg == "") { bad("empty pipe segment", raw); return }
    split(seg, tok, /[[:space:]]+/); first = tok[1]
    if (first ~ /^(if|then|else|elif|fi|while|until|for|do|done|case|esac|eval|xargs|bash|sh|zsh|exec|env|sudo|time|source|alias|function|read|tee|nohup|command)$/) { bad("keyword or wrapper not allowed: " first, raw); return }
    if (q > 1) { if (first !~ /^(grep|jq|head|tail|sort|uniq|wc|column|less)$/) bad("pipe target not allowed: " first, raw); else check_filter(seg, raw); continue }
    if (first == "aws") check_aws(seg, raw)
    else if (first == "dig" || first == "nslookup") { if (seg !~ /^[A-Za-z0-9_.@:+=%\/ Q-]*$/) bad("dig/nslookup arguments", raw) }
    else if (first == "curl") check_curl(seg, raw)
    else if (first == "openssl") check_openssl(seg, raw)
    else bad("command not allowed: " first, raw)
  }
}
function cmd_feed(line) {
  # backslash continuation (a comment line ending in a backslash does not continue)
  if (line ~ /\\[[:space:]]*$/ && line !~ /(^|[[:space:]])#/) { sub(/\\[[:space:]]*$/, "", line); pend = pend line " "; return }
  check_cmd(pend line); pend = ""
}
function cmd_flush() { if (pend != "") { check_cmd(pend); pend = "" } }
BEGIN { mode = 0; pend = ""; para = ""; html = 0 }
{
  line = $0
  if (line ~ /[\001-\010\013-\037\177]/) bad("control character (NUL, CR, ...)", line)
  if (mode) {   # inside a column-0 three-backtick fence: 1 = commands, 2 = data
    if (line ~ /^ ? ? ?```+[ \t]*$/) { if (mode == 1) cmd_flush(); mode = 0; next }
    if (mode == 1) cmd_feed(line)
    next
  }
  # mode 0: prose
  if (line ~ /^```[ \t]*(sh|zsh)[ \t]*$/) { para_flush(); mode = 1; next }
  if (line ~ /^```[ \t]*(json|text|hcl)[ \t]*$/) { para_flush(); mode = 2; next }
  if (line ~ /```|~~~/) { para_flush(); bad("only column-0 sh, zsh, json, text and hcl backtick fences are allowed", line); next }
  if (line ~ /<(pre|code)([ >]|$)/) html = 1
  if (html) { if (has_cmd(line)) bad("command inside an HTML pre/code block", line); if (line ~ /<\/(pre|code)>/) html = 0 }
  if (line ~ /^ ? ? ?>/ && has_cmd(line)) { bad("command inside a blockquote", line); next }
  if (line ~ /^[[:space:]]+[^[:space:]]/ && has_cmd(line) && !html) { bad("command in an indented block or list continuation (write it at column 0)", line); next }
  if (line ~ /^[[:space:]]*$/) { para_flush(); next }
  para = para (para == "" ? "" : " ") line
}
END {
  para_flush(); cmd_flush()
  if (mode) bad("a code fence is not closed", "")
  printf "%s", out
  if (nbad) exit 1
  printf "TRYSCAN-OK %d\n", NR
}
'
