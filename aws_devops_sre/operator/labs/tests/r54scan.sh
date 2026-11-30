#!/usr/bin/env bash
# Usage: r54scan.sh FILE...    Reads files only. Works on bash 3.2 and BSD awk/perl.
# R54: a "#" comment (full-line or trailing) in a shell block meant for pasting. macOS interactive zsh does not treat "#" as a
# comment, so a pasted comment becomes arguments or an open quote. Put the note in prose.
# Scanned: code fences labelled sh, zsh, bash, shell or console, and unlabelled fences. Not scanned: any other label (text, json, hcl,
# yaml, python, ...). Inside a scanned fence a "#" is a comment start only when it begins a word outside quotes: it is fine inside
# single or double quotes (also across lines), after a backslash, mid-word (foo#bar, URL fragments, %23), after "$" or "{" ($#, ${#x}),
# and inside a heredoc body.
# Known gaps (a lint, not a shell parser; no repo file hits them): a "$'it\'s'" string (the escaped quote ends it early); "${x/ #/}"
# (space then # inside braces) is a false positive; 4-space indented code and blockquoted fences are not seen as fences (day.sh refuses
# those elsewhere); fence labels such as {.sh} are treated as "other"; HTML-comment text inside a shell fence is removed before the scan;
# an apostrophe in plain output text of an unlabelled or console fence opens a quote that hides later lines (label output as text).
# Output: one "file: line" per offending line, then exit 1; or "R54-OK N" (N = files read) and exit 0. A missing file exits 2.
set -u
set -o pipefail
export LC_ALL=C
[ $# -ge 1 ] || { echo "usage: r54scan.sh FILE..." >&2; exit 2; }
for f in "$@"; do [ -f "$f" ] || { echo "r54scan: no such file: $f" >&2; exit 2; }; done
bad=0
for f in "$@"; do
  # HTML comments are neither text nor code (same rule as day.sh)
  out=$(/usr/bin/perl -0pe 's/<!--.*?-->//gs' "$f" | awk -v F="$f" '
function fstep(l,   t, c, n, ind, i) {
  gsub(/\t/, "    ", l); t = l; sub(/^ +/, "", t); ind = length(l) - length(t)
  c = fence ? fch : substr(t, 1, 1)
  if (c != "`" && c != "~") return 0
  n = 0; while (substr(t, n + 1, 1) == c) n++
  i = substr(t, n + 1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", i)
  if (fence) { if (n >= flen && i == "" && ind < find + 4) { fence = 0; return 2 } return 0 }
  if (n < 3 || (c == "`" && index(i, "`"))) return 0
  fence = 1; fch = c; flen = n; find = ind; label = i
  return 1
}
{
  k = fstep($0)
  if (k == 1) { sh = (label == "" || tolower(label) ~ /^(sh|zsh|bash|shell|console)/); inq = ""; hd = ""; next }
  if (k == 2 || !fence || !sh) next
  line = $0
  if (hd != "") { t = line; if (hdtab || find > 0) sub(/^[ \t]+/, "", t); if (t == hd) hd = ""; next }
  n = length(line); prev = " "
  for (i = 1; i <= n; i++) {
    c = substr(line, i, 1)
    if (inq == "\047") { if (c == "\047") inq = ""; prev = c; continue }
    if (inq == "\"") { if (c == "\\") { i++; continue } if (c == "\"") inq = ""; prev = c; continue }
    if (c == "\\") { i++; prev = "x"; continue }
    if (c == "\047") { inq = "\047"; prev = c; continue }
    if (c == "\"") { inq = "\""; prev = c; continue }
    if (c == "#" && prev ~ /[ \t;&|()`]/) { print F ": " line; break }
    if (c == "<" && substr(line, i, 2) == "<<" && substr(line, i, 3) != "<<<" && substr(line, i - 1, 1) != "<") {
      rest = substr(line, i + 2); hdtab = 0
      if (substr(rest, 1, 1) == "-") { hdtab = 1; rest = substr(rest, 2) }
      sub(/^[ \t]+/, "", rest)
      if (match(rest, /^("[^"]*"|\047[^\047]*\047|\\?[A-Za-z_][A-Za-z0-9_-]*)/)) {
        w = substr(rest, 1, RLENGTH); gsub(/["\047\\]/, "", w); hd = w
      }
    }
    prev = c
  }
}') || { echo "r54scan: scan failed (perl or awk error): $f" >&2; exit 2; }
  if [ -n "$out" ]; then printf '%s\n' "$out"; bad=1; fi
done
if [ "$bad" = 1 ]; then exit 1; fi
echo "R54-OK $#"
