#!/usr/bin/env bash
# Usage: day.sh NN        (NN = 00..11)      Env: OP_DIR = the operator/ directory (default: two levels above this file)
# Static checker for one day's content and lab files (Tasks 11-17, 19). Reads files only; no AWS, no network.
# Exit 0 = every check passed, 1 = at least one FAIL, 2 = usage. Works on bash 3.2 and BSD tools.
#
# Checks (each prints PASS or FAIL):
#   files      content/dayNN.md and labs/dayNN/{README,SOLUTION,teardown}.md exist and hold real text (README and SOLUTION >= 40 words, teardown >= 20)
#   title      first line is "# Day N - ..." or "# Day N — ..."
#   sections   the 13 day sections, in order, each once; every section holds a minimum of words (not just a heading);
#              "Spaced review" required from Day 2, forbidden on Days 0 and 1
#   exercises  exactly 4 "### Exercise" blocks, each with ONE non-empty **Hint** and ONE non-empty **Solution sketch** of its own
#   guidance   AWS guidance has Recommendations (>= 3), Use cases (>= 2), Practice (>= 2), each item with an http link
#   done       "Done when" has at least 3 "- [ ]" items
#   length     content file has 250 to 450 lines
#   ids        no 12-digit group except 111111111111 and 222222222222, and no 4-4-4 split of one joined by dashes (zero-width
#              characters are ignored, UUIDs are skipped); no access-key pattern; raw files, comments included;
#              state files, generated.tf, plans, lock files are skipped
#   bytes      content and lab markdown are valid UTF-8 without NUL bytes
#   fences     every code fence in them is closed (CommonMark rule) and none sits behind a > or list marker
#   links      every relative markdown link resolves; links to later day files, checkpoints and the capstone are allowed
#              (reported as INFO) because those files are written by later tasks (ruling R3)
#   terraform  no terraform apply/destroy/plan/import/state/output/workspace... (flags in between, a path or quotes in front,
#              backslash line breaks, init without -backend=false) in any code fence (any label, info string or
#              indentation) except column-0 ```json, ```text and ```hcl output, or in inline code (any number of backticks). Every script in labs/dayNN (subfolders too) that runs terraform, an aws_a/aws_b/
#              aws_use1 wrapper or a raw aws call must call require_account on a NON-comment line BEFORE the first call
#              (comments, heredoc bodies and quoted text do not count)
#   tryatwork  ruling R51, tests/tryscan.sh: a strict allow-list that fails closed. Commands only in column-0 sh/zsh fences; each line is a
#              read-only aws call (describe/get/list/search/lookup/head/batch-get), dig, nslookup, curl -I, openssl s_client, VAR=value,
#              or VAR=$(aws ... read ...), optionally piped to grep/jq/head/...; inline code passes the same rules and prose may not pair `aws` with
#              a mutating verb. The scanner must exit 0 and print its TRYSCAN-OK line, so a broken scanner fails the day
#   forbidden  no NAT gateway or EKS resource block or create command (in code, scripts, .tf); a sentence naming them is fine
#   gnu        no GNU-only flags in shell code fences (sed -i 'script' without a suffix argument, grep -P, readlink -f, date -d, ...)
#   r54        no "#" comment (full-line or trailing) in a pasteable shell fence (sh, zsh, bash, shell, console, unlabelled) of the day's files;
#              Day 0 also checks operator/README.md, labs/layers/*/README.md, content/checkpoint*.md, content/capstone.md and every labs/**/*.md outside tests, out and capstone/work. Details and exemptions: r54scan.sh
#   syntax     bash -n on every labs/dayNN script, subfolders included
#   faults     no spoiler tied to a fault drill ("root cause", "the fault is", "Cause:", "the blind drill picks a wrong external id") outside SOLUTION.md
#   teardown   the day file links its labs/dayNN/teardown.md
# Exemptions: none. Days 10 and 11 get the same rules; this script accepts only 00..11, so checkpoint1.md, checkpoint2.md
# and capstone.md get no per-day check here. The r54 check is the exception: Day 0 runs it over content/checkpoint*.md,
# content/capstone.md and every labs/**/*.md (see r54 above), so those files are covered for that rule only.
set -u
export LC_ALL=C   # bytes, not characters: awk must not stop on an invalid sequence (the bytes check reports it)
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
OP=${OP_DIR:-$(cd "$HERE/../.." && pwd)}
G=/usr/bin/grep

nn=${1:-}
case "$nn" in 0[0-9]|1[01]) ;; *) echo "usage: day.sh NN   (00..11)" >&2; exit 2 ;; esac
[ $# -eq 1 ] || { echo "usage: day.sh NN   (00..11)" >&2; exit 2; }
n=$((10#$nn))
C=$OP/content/day$nn.md
L=$OP/labs/day$nn
FAILS=0
pass() { echo "PASS  $*"; }
bad()  { echo "FAIL  $*"; FAILS=$((FAILS+1)); }
info() { echo "INFO  $*"; }
words() { wc -w | tr -d ' '; }
clean() { /usr/bin/perl -0pe 's/<!--.*?-->//gs' "$1"; }   # HTML comments never count as text or code
# CommonMark fence tracking for every awk below. fstep(line): 1 = opener, 2 = closer, 0 = any other line (then `fence` says if it is inside).
# A fence closes on the same character, at least as long as the opener, with nothing after it. `data` is set only for a column-0
# three-backtick json, text or hcl fence (output or data); `label` is the whole info string.
FSTEP='
function fstep(l,   t, c, n, ind, i) {
  gsub(/\t/, "    ", l); t = l; sub(/^ +/, "", t); ind = length(l) - length(t)
  c = fence ? fch : substr(t, 1, 1)
  if (c != "`" && c != "~") return 0
  n = 0; while (substr(t, n + 1, 1) == c) n++
  i = substr(t, n + 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", i)
  if (fence) { if (n >= flen && i == "" && ind < find + 4) { fence = 0; return 2 } return 0 }
  if (n < 3 || (c == "`" && index(i, "`"))) return 0
  fence = 1; fch = c; flen = n; find = ind; label = i
  data = (c == "`" && n == 3 && ind == 0 && i ~ /^(json|text|hcl)$/)
  return 1
}'
fenceless() { clean "$1" | awk "$FSTEP"' {k = fstep($0)} !k && !fence {print}'; }
fenced()    { clean "$1" | awk "$FSTEP"' {k = fstep($0)} !k && fence {print}'; }
# code that a learner may paste: unlabelled and sh/zsh/bash/shell/console fences
shellfenced() { clean "$1" | awk "$FSTEP"' {k = fstep($0)} !k && fence && (label == "" || label ~ /^(sh|zsh|bash|shell|console)/) {print}'; }
# every fence except column-0 json/text/hcl output, info strings included
scanfenced() { clean "$1" | awk "$FSTEP"' {k = fstep($0)} k == 1 && !data {print label} !k && fence && !data {print}'; }
# join backslash-continued lines (a command split over lines is one command)
joinlines() { awk '{ if (sub(/\\[[:space:]]*$/, "")) { acc = acc $0 " "; next } print acc $0; acc = "" } END { if (acc != "") print acc }'; }
# inline code spans of any backtick count: `x`, ``x``
spans() { /usr/bin/perl -ne 'while (/(`+)(.+?)\1/g) { my $t = $2; $t =~ s/^\s+|\s+$//g; print "$t\n" }'; }

# ---- files ----
files_ok=1
need_words() { # need_words FILE MIN
  if [ ! -s "$1" ]; then bad "files: missing or empty: ${1#"$OP"/}"; files_ok=0; return; fi
  local w; w=$(words < "$1")
  if [ "$w" -lt "$2" ]; then bad "files: ${1#"$OP"/} has only $w words (need $2)"; files_ok=0; fi
}
need_words "$C" 200
need_words "$L/README.md" 40
need_words "$L/SOLUTION.md" 40
need_words "$L/teardown.md" 20
[ "$files_ok" = 1 ] && pass "files: content and lab trio exist and hold text"
if [ ! -s "$C" ]; then echo "day.sh: cannot go on without $C"; exit 1; fi

# every text file of the lab (subfolders included), skipping state, plans, lock files, generated config, backups, .terraform
labfiles() {
  [ -d "$L" ] || return 0
  find "$L" -type f ! -path '*/.terraform/*' ! -name '*.tfstate' ! -name '*.tfstate.*' ! -name '*.tfplan' ! -name generated.tf \
    ! -name '.terraform.lock.hcl' ! -name '*.bak' ! -name '.DS_Store' | sort
}
labscripts() { labfiles | $G '\.sh$'; }

# ---- title ----
first=$(sed -n 1p "$C")
case "$first" in
  "# Day $n "*|"# Day $n") pass "title: $first" ;;
  *) bad "title: first line must start with '# Day $n' (got: $first)" ;;
esac

# ---- sections: present, unique, in order, non-empty (a heading inside a code fence is not a heading) ----
lineof() { fenceless "$C" | $G -n -E "$1" | sed -n '1s/:.*//p'; }
section() { # body lines of a ## section (heading regex given)
  clean "$C" | awk -v pat="$1" "$FSTEP"' {fstep($0)} !fence && $0 ~ pat {on=1; next} on && !fence && /^## /{exit} on{print}'
}
dups=$(fenceless "$C" | $G -E '^## ' | sort | uniq -d)
order_ok=1
if [ -n "$dups" ]; then bad "sections: duplicate heading: $(echo "$dups" | sed -n 1p)"; order_ok=0; fi
prev=0
# name|minimum words
for spec in "Why this matters|25" "Predict first|30" "Core concepts|150" "AWS guidance|80" "Evidence map|25" "Lab|60" "Exercises|120" \
            "Anti-patterns|25" "Try at work (read-only)|25" "With / without AI|20" "Done when|15"; do
  name=${spec%|*}; min=${spec#*|}
  rx=$(printf '%s' "$name" | sed -e 's/[()]/[&]/g')
  ln=$(lineof "^## $rx\$")
  if [ -z "$ln" ]; then bad "sections: missing '## $name'"; order_ok=0; continue; fi
  if [ "$ln" -le "$prev" ]; then bad "sections: '## $name' is out of order (line $ln, after line $prev)"; order_ok=0; fi
  prev=$ln
  w=$(section "^## $rx\$" | $G -v -E '^#{1,6} ' | words)
  if [ "$w" -lt "$min" ]; then bad "sections: '## $name' holds only $w words (need $min): a heading is not content"; order_ok=0; fi
done
sr=$(lineof '^## Spaced review')
td=$(lineof '^## Teardown$')
if [ -z "$td" ]; then bad "sections: missing '## Teardown'"; order_ok=0
else
  [ "$td" -gt "$prev" ] || { bad "sections: '## Teardown' must come after Done when / Spaced review"; order_ok=0; }
  tdw=$(section '^## Teardown$' | words)
  [ "$tdw" -ge 10 ] || { bad "sections: '## Teardown' holds only $tdw words (need 10)"; order_ok=0; }
fi
if [ "$n" -ge 2 ]; then
  if [ -z "$sr" ]; then bad "sections: Day $n needs '## Spaced review' after Done when"; order_ok=0
  else
    dw=$(lineof '^## Done when$')
    if [ -n "$dw" ] && [ "$sr" -le "$dw" ]; then bad "sections: Spaced review must come after Done when"; order_ok=0; fi
    if [ -n "$td" ] && [ "$sr" -ge "$td" ]; then bad "sections: Spaced review must come before Teardown"; order_ok=0; fi
    w=$(section '^## Spaced review' | words)
    [ "$w" -ge 15 ] || { bad "sections: Spaced review holds only $w words (need 15)"; order_ok=0; }
  fi
else
  if [ -n "$sr" ]; then bad "sections: Day $n must not have '## Spaced review' (nothing to review yet)"; order_ok=0; fi
fi
[ "$order_ok" = 1 ] && pass "sections: all present, unique, in order, with text"

# ---- exercises: exactly four blocks, each with its own Hint and Solution sketch ----
res=$(section '^## Exercises$' | awk '
  function words_of(s,   a) { return split(s, a, /[[:space:]]+/) - (s ~ /^[[:space:]]*$/ ? 1 : 0) }
  function close_block() {
    if (!inb) return
    if (hn != 1) err = err " exercise " blocks ": " hn " Hint labels;"
    else if (hw < 3) err = err " exercise " blocks ": empty Hint;"
    if (sn != 1) err = err " exercise " blocks ": " sn " Solution sketch labels;"
    else if (sw < 5) err = err " exercise " blocks ": empty Solution sketch;"
  }
  /^### Exercise/ { close_block(); blocks++; inb=1; hn=0; sn=0; hw=0; sw=0; cur=""; next }
  inb && /^\*\*Hint/ { hn++; cur="h"; t=$0; sub(/^\*\*Hint[^*]*\*\*:?/, "", t); hw += words_of(t); next }
  inb && /^\*\*Solution sketch/ { sn++; cur="s"; t=$0; sub(/^\*\*Solution sketch[^*]*\*\*:?/, "", t); sw += words_of(t); next }
  inb && /^[[:space:]]*$/ { cur=""; next }
  inb && cur=="h" { hw += words_of($0); next }
  inb && cur=="s" { sw += words_of($0); next }
  END { close_block(); print blocks+0 "|" err }')
nb=${res%%|*}; err=${res#*|}
if [ "$nb" = 4 ] && [ -z "$err" ]; then pass "exercises: 4, each with its own Hint and Solution sketch"
else bad "exercises: need exactly 4 exercises, each with one non-empty Hint and one non-empty Solution sketch (found $nb blocks;$err)"; fi

# ---- AWS guidance ----
ag=$(section '^## AWS guidance$')
sub() { # count list items (an item runs until the next item or blank line) that hold an http link, under ### HEADING
  printf '%s\n' "$ag" | awk -v h="### $1" '
    function flush() { if (item && has) c++; item = 0; has = 0 }
    $0==h {on=1; next}
    on && /^###? / {exit}
    on && /^([0-9]+\.|-) / {flush(); item = 1}
    on && item && /\]\(https?:\/\// {has = 1}
    on && NF==0 {flush()}
    END {flush(); print c+0}'
}
r=$(sub "Recommendations"); u=$(sub "Use cases"); p=$(sub "Practice")
if [ "$r" -ge 3 ] && [ "$u" -ge 2 ] && [ "$p" -ge 2 ]; then pass "guidance: $r recommendations, $u use cases, $p practice links, each with a URL"
else bad "guidance: need >= 3 recommendations, >= 2 use cases, >= 2 practice items, each with a URL (found $r / $u / $p)"; fi

# ---- done when ----
dwn=$(section '^## Done when$' | $G -c -E '^- \[ \] ')
[ "$dwn" -ge 3 ] && pass "done: $dwn self-check items" || bad "done: 'Done when' needs >= 3 '- [ ]' items (found $dwn)"

# ---- length ----
lines=$(wc -l < "$C" | tr -d ' ')
if [ "$lines" -ge 250 ] && [ "$lines" -le 450 ]; then pass "length: $lines lines"
else bad "length: $lines lines (need 250 to 450)"; fi

# ---- ids and keys ----
# An account-like id is a 12-digit group, or a 4-4-4 split of one joined by dashes (hyphen, non-breaking hyphen, en dash, minus).
# Zero-width characters are removed first. UUIDs, dates, ports, prices, spaced or dotted numbers are not ids.
idscan() { # idscan FILE... : prints file:line:digits for each offender
  /usr/bin/perl -CSDA -e '
    while (<>) {
      my $l = $_;
      $l =~ s/[\x{200B}\x{200C}\x{200D}\x{2060}\x{FEFF}]//g;
      $l =~ s/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/UUID/g;
      while ($l =~ /(?<!\d)(\d{12})(?!\d)/g) {
        next if $1 eq "111111111111" || $1 eq "222222222222";
        next if $1 =~ /^20\d\d(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])([01]\d|2[0-3])[0-5]\d$/;   # a YYYYMMDDHHMM time stamp or build tag
        print "$ARGV:$.:$1\n"; }
      while ($l =~ /(?<!\d)(\d{4})[-\x{2010}-\x{2015}\x{2212}](\d{4})[-\x{2010}-\x{2015}\x{2212}](\d{4})(?!\d)/g) { print "$ARGV:$.:$1$2$3\n"; }
    } continue { close ARGV if eof; }' "$@"
}
IDFILES=("$C")
while IFS= read -r f; do [ -n "$f" ] && IDFILES+=("$f"); done < <(labfiles)
ids=$(idscan "${IDFILES[@]}" 2>/dev/null)   # raw files: an id hidden in an HTML comment is still committed
if [ -n "$ids" ]; then bad "ids: account-like 12-digit number(s) other than the placeholders: $(echo "$ids" | sed -n 1p) (and $(echo "$ids" | wc -l | tr -d ' ') in all)"
else pass "ids: only placeholder account ids"; fi
if $G -q -E 'AKIA[0-9A-Z]{16}|ASIA[0-9A-Z]{16}|aws_secret_access_key *= *[A-Za-z0-9/+]{20}' "${IDFILES[@]}" 2>/dev/null; then bad "ids: something that looks like an access key"; fi

# ---- markdown files of the day ----
mdfiles=("$C")
for f in "$L/README.md" "$L/SOLUTION.md" "$L/teardown.md" "$L"/plan-cards.md; do [ -f "$f" ] && mdfiles+=("$f"); done

# ---- bytes and fences: readable UTF-8 without NUL; every fence closed and not behind a quote or list marker ----
by_bad=0; fn_bad=0
for f in "${mdfiles[@]}"; do
  if ! tr -d '\000' < "$f" | cmp -s - "$f"; then bad "bytes: ${f#"$OP"/} holds a NUL byte or cannot be read"; by_bad=1; fi
  if ! iconv -f UTF-8 -t UTF-8 < "$f" >/dev/null 2>&1; then bad "bytes: ${f#"$OP"/} is not valid UTF-8"; by_bad=1; fi
  fn=$(clean "$f" | awk "$FSTEP"' {k = fstep($0)} k == 1 {at = $0}
    !k && !fence && /^[ \t]*(>|[-*+][ \t]|[0-9]+[.)][ \t]).*(```|~~~)/ {print "fence behind a quote or list marker: " $0}
    END {if (fence) print "fence is not closed: " at; print "FENCES-OK"}')
  if [ "$fn" != FENCES-OK ]; then bad "fences: ${f#"$OP"/}: $(printf '%s\n' "$fn" | sed -n 1p)"; fn_bad=1; fi
done
[ "$by_bad" = 0 ] && pass "bytes: valid UTF-8, no NUL"
[ "$fn_bad" = 0 ] && pass "fences: all closed"

# ---- links ----
link_bad=0; later=""
for f in "${mdfiles[@]}"; do
  dir=$(dirname "$f")
  targets=$(fenceless "$f" | $G -o -E '\]\([^)[:space:]]+\)' | sed -e 's/^](//' -e 's/)$//')
  for t in $targets; do
    case "$t" in http://*|https://*|mailto:*|\#*) continue ;; esac
    path=${t%%#*}
    [ -n "$path" ] || continue
    if [ -e "$dir/$path" ]; then continue; fi
    case "$path" in
      */day0[0-9].md|day0[0-9].md|*/day1[01].md|day1[01].md|*/checkpoint[12].md|checkpoint[12].md|*/capstone.md|capstone.md)
        later="$later ${path##*/}" ;;
      *) bad "links: ${f#"$OP"/} -> $t does not resolve"; link_bad=1 ;;
    esac
  done
done
[ "$link_bad" = 0 ] && pass "links: every relative link resolves or is a later day file"
[ -z "$later" ] || info "links to later files (allowed until Task 19): $(echo $later | tr ' ' '\n' | sort -u | tr '\n' ' ')"

# ---- terraform: no bare commands in fences (any indentation) or inline code; scripts must guard ----
TFVERBS='apply|destroy|plan|import|state|output|refresh|taint|untaint|workspace|console|force-unlock'
TFFLAGS="(([[:space:]]+-chdir=(\"[^\"]*\"|'[^']*'|[^[:space:]]+))|([[:space:]]+-chdir[[:space:]]+[^[:space:]]+)|([[:space:]]+-[^[:space:]=]+(=[^[:space:]]+)?))*"
TFBEG="(^|[^A-Za-z0-9_-])([^[:space:]\"']*/)?terraform[\"']?$TFFLAGS[[:space:]]+[\"']?"
TFEND="[\"']?([[:space:];)&|\"]|\$)"
TFRX="${TFBEG}(${TFVERBS})${TFEND}"
TFINIT="${TFBEG}init${TFEND}"
tf_bad=0
for f in "${mdfiles[@]}"; do
  snippets=$( { scanfenced "$f" | joinlines | $G -v -E '^[[:space:]]*#'; fenceless "$f" | spans; } )
  hits=$(printf '%s\n' "$snippets" | { $G -E "$TFRX|$TFINIT" || true; } | $G -v -e 'init.*-backend=false')
  if [ -n "$hits" ]; then bad "terraform: bare terraform command in ${f#"$OP"/}: $(echo "$hits" | sed -n 1p) (use ./up.sh, ./tf.sh or the drill wrapper)"; tf_bad=1; fi
done
# script_guard FILE -> NONE (no call), NOGUARD, LATE (guard after the first call) or OK. Comments, heredoc bodies and quoted text do not count.
script_guard() {
  awk '
    inhd { if ($0 ~ ("^[[:space:]]*" tag "[[:space:]]*$")) inhd = 0; next }
    /^[[:space:]]*#/ { next }
    {
      line = $0
      if (match(line, /<<-?[[:space:]]*\\?["\047]?[A-Za-z_][A-Za-z_0-9]*["\047]?/)) {
        t = substr(line, RSTART, RLENGTH); gsub(/<<-?[[:space:]]*\\?["\047]?/, "", t); gsub(/["\047]/, "", t); tag = t; inhd = 1
      }
      gsub(/"[^"]*"/, "Q", line); gsub(/\047[^\047]*\047/, "Q", line)
      if (!g && line ~ /(^|[[:space:];&|({])require_account[[:space:]]+(A|B|Q|\$)/) g = NR
      if (!c && (line ~ /(^|[^A-Za-z0-9_.\/-])([^[:space:]]*\/)?terraform[[:space:]]/ || \
                 line ~ /(^|[^A-Za-z0-9_])(aws_a|aws_b|aws_use1|aws_b_use1)[[:space:]]/ || \
                 line ~ /(^|[;&|({`]|[[:space:]])aws[[:space:]]+([$"a-z-]|Q)/)) c = NR
    }
    END { if (!c) print "NONE"; else if (!g) print "NOGUARD"; else if (g > c) print "LATE"; else print "OK" }' "$1"
}
while IFS= read -r s; do
  [ -n "$s" ] || continue
  case $(script_guard "$s") in
    NOGUARD) bad "terraform: ${s#"$OP"/} runs terraform, an aws wrapper or aws without calling require_account on a non-comment line"; tf_bad=1 ;;
    LATE) bad "terraform: ${s#"$OP"/} calls terraform or aws before require_account"; tf_bad=1 ;;
  esac
done < <(labscripts)
[ "$tf_bad" = 0 ] && pass "terraform: no bare terraform; scripts are guarded"

# ---- Try at work: tryscan.sh (ruling R51) is a strict allow-list lint that fails closed; see its header ----
tw=$(section '^## Try at work [(]read-only[)]$')
tw_n=$(printf '%s\n' "$tw" | wc -l | tr -d ' ')
tw_out=$(printf '%s\n' "$tw" | /bin/bash "$HERE/tryscan.sh" 2>&1); tw_rc=$?
# only rc 0 AND exactly the sentinel for this number of lines is a pass (a missing or broken scanner prints neither)
if [ "$tw_rc" = 0 ] && [ "$tw_out" = "TRYSCAN-OK $tw_n" ]; then pass "tryatwork: only read-only commands in sh/zsh fences, no mutating verbs in prose"
else bad "tryatwork: not read-only, or tryscan.sh did not run (rc $tw_rc): $(printf '%s\n' "$tw_out" | sed -n 1p) (and $(printf '%s\n' "$tw_out" | wc -l | tr -d ' ') in all)"; fi

# ---- forbidden resources: NAT gateways and EKS (a sentence that names them is fine; a resource or command is not) ----
FBRX='resource[[:space:]]+"aws_nat_gateway"|resource[[:space:]]+"aws_eks_[a-z_]*"|create-nat-gateway|(^|[[:space:]])eks[[:space:]]+create-cluster|(^|[[:space:]])eksctl[[:space:]]+create'
fb=$( { for f in "${mdfiles[@]}"; do { fenced "$f"; fenceless "$f" | spans; }; done
        labfiles | $G -v '\.md$' | while IFS= read -r f; do sed -e '/^[[:space:]]*#/d' "$f"; done; } | $G -i -E "$FBRX" | sed -n 1p)
if [ -n "$fb" ]; then bad "forbidden: NAT gateway or EKS resource or command: $fb"; else pass "forbidden: no NAT gateway or EKS resource"; fi

# ---- GNU-only flags in shell fences (GNU sed -i takes the script right after -i; BSD needs a suffix argument, possibly empty) ----
GNURX='(^|[[:space:];|&])(sed[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*-i[[:space:]]+(-e|"[^"]|\047[^\047]|[^\047"[:space:]-])|sed[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*-r[[:space:]]|grep[[:space:]]+-[a-zA-Z]*P|readlink[[:space:]]+-f|date[[:space:]]+-d|xargs[[:space:]]+-r|stat[[:space:]]+-c|find[[:space:]].*-printf|sort[[:space:]]+-V|cp[[:space:]]+--parents|ls[[:space:]]+--color)'
gnu=$(for f in "${mdfiles[@]}"; do
  shellfenced "$f" | joinlines
done | $G -E "$(printf '%s' "$GNURX" | sed "s/\\\\047/'/g")" | sed -n 1p)
if [ -n "$gnu" ]; then bad "gnu: GNU-only flag in a shell block (macOS/zsh): $gnu"; else pass "gnu: no GNU-only flags in shell blocks"; fi

# ---- R54: no "#" comment (full-line or trailing) in a pasteable shell block; macOS interactive zsh does not ignore it ----
# r54scan.sh decides what is a comment (quotes, heredocs, ${#x}, URL fragments are fine). Day 0 also covers the repo-level docs,
# which belong to no single day: operator/README.md, the layer READMEs, the checkpoints, the capstone and the other lab markdown. A missing or broken scanner fails the day.
r54files=("${mdfiles[@]}")
if [ "$n" = 0 ]; then
  [ -f "$OP/README.md" ] && r54files+=("$OP/README.md")
  for f in "$OP"/labs/layers/*/README.md "$OP"/content/checkpoint*.md "$OP"/content/capstone.md; do [ -f "$f" ] && r54files+=("$f"); done
  # every other lab markdown file of the track (capstone, faults, checkpoint keys, day 9 ...), except tests, generated output and the learner's own work
  while IFS= read -r f; do r54files+=("$f"); done < <(find "$OP/labs" -type f -name '*.md' ! -path "$OP/labs/tests/*" ! -path "$OP/labs/out/*" ! -path "$OP/labs/capstone/work/*" ! -path '*/.terraform/*' ! -path "$OP/labs/layers/*/README.md" | sort)
fi
r54_out=$(/bin/bash "$HERE/r54scan.sh" "${r54files[@]}" 2>&1); r54_rc=$?
if [ "$r54_rc" = 0 ] && [ "$r54_out" = "R54-OK ${#r54files[@]}" ]; then pass "r54: no # comments in shell blocks (${#r54files[@]} files)"
else bad "r54: # comment in a shell block (macOS zsh does not ignore it; move the note to prose), or r54scan.sh did not run (rc $r54_rc): $(printf '%s\n' "$r54_out" | sed -n 1,3p | sed "s#$OP/##" | tr '\n' '|')"; fi

# ---- syntax ----
syn_bad=0
while IFS= read -r s; do
  [ -n "$s" ] || continue
  bash -n "$s" 2>/dev/null || { bad "syntax: bash -n fails for ${s#"$OP"/}"; syn_bad=1; }
done < <(labscripts)
[ "$syn_bad" = 0 ] && pass "syntax: lab scripts parse"

# ---- spoilers outside SOLUTION ----
# Fault-drill wording only. Fine: "find the root cause yourself", "the fault is injected by ./fault.sh 7", "the break is 10 minutes",
# "the blind drill changes one thing; check the listener". Not fine: a label "Root cause:", "the fault is the principal", or a sentence that
# says what a drill changes ("the drill removes the principal from the trust policy", "the blind drill picks a wrong external id").
spoil() { # spoil FILE : prints the first offending sentence
  clean "$1" | /usr/bin/perl -ne '
    BEGIN { $t = qr/(external[- ]?id|principal|trust policy|permission policy|inline policy|route table|security group|listener rule|listener on|health check)/i;
            $v = qr/\b(picks|picked|chooses|chose|selects|selected|breaks|broke|changes|changed|removes|removed|swaps|swapped|replaces|replaced|deletes|deleted|injects|injected|sets|set)\b/i }
    for my $sent (split /(?<=[.!?])\s+|;\s+/, $_) {
      if ($sent =~ /^\s*(\*\*)?(root cause|cause)(\*\*)?\s*:(?!\s*(unknown|yours|for you|find|you\b|not\b))|\broot cause (is|was) (the|a|an) (?!one\b)|\bwhy it (breaks|broke)(\*\*)?\s*:(?!\s*(unknown|yours|for you|find))|fault explanation|\bthe (blind )?(fault|break) (is|was) (?!injected|chosen|picked|random|recorded|hidden|\d|about|a number|ten\b)|^\s*(what was broken|the answer)\s*:/i) { print $sent; exit }
      if ($sent =~ /\b(drill|fault|blind|break|hidden change)\b/i && $sent =~ /$v[^.;]*$t/) { print $sent; exit }
    }'
}
fe=0
for f in "$C" "$L/README.md" "$L/teardown.md" "$L/plan-cards.md"; do
  [ -f "$f" ] || continue
  h=$(spoil "$f")
  if [ -n "$h" ]; then bad "faults: explanation outside SOLUTION.md in ${f#"$OP"/}: $h"; fe=1; fi
done
[ "$fe" = 0 ] && pass "faults: no fault explanation outside SOLUTION.md"

# ---- teardown link ----
if $G -q "labs/day$nn/teardown.md" "$C"; then pass "teardown: day file links labs/day$nn/teardown.md"
else bad "teardown: the day file must link labs/day$nn/teardown.md"; fi

echo
if [ "$FAILS" -gt 0 ]; then echo "day.sh $nn: $FAILS check(s) failed"; exit 1; fi
echo "day.sh $nn: all checks passed"
