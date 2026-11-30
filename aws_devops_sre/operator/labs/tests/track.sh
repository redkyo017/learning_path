#!/usr/bin/env bash
# Usage: track.sh [--only STEP]... | --list        (Task 19: whole-track verification, one entry point)
# Runs named steps; each prints PASS, FAIL or SKIP, then a summary and a final line:
#   PASS | PASS WITH SKIPS | FAIL      Exit: 0 = PASS or PASS WITH SKIPS, 1 = a step failed, 2 = usage.
# A step that cannot run is SKIP with the reason; a skip is never counted as a pass. Reads files only: no AWS, no network, no downloads.
# Steps (see --list): run (all hermetic tests, takes minutes: select it separately), contract (4 layers), day00..day11 (day09 = the
#   capstone files, which have no dayNN.md), fmt, tf-base tf-service tf-edge tf-xacct tf-partner (validate + test in a temp copy),
#   links (relative links and #anchors in every .md under aws_devops_sre except docs/superpowers; targets must stay inside the repo, i.e. under the parent of aws_devops_sre), syntax (bash -n on every .sh),
#   json (jq), yaml (ruby or python3 with yaml), secrets (12-digit ids, access keys, private keys, emails, absolute user paths).
# Env: TRACK_AWS_DIR   the aws_devops_sre directory (default: three levels above this file)
#      TRACK_PLUGIN_DIR  directory holding the terraform aws provider (init -plugin-dir). Unset or missing: the tf-* steps SKIP.
#      TRACK_WRAP      optional command prefix for terraform, e.g. "sandbox-exec -f deny.sb" (no outbound network)
#      TRACK_EXTRA_SCAN  space-separated files under TRACK_AWS_DIR scanned by "secrets" besides the operator tree
#                        (default: README.md STRATEGY.md COST.md REFRESH_LOG.md)
# secrets: documented exceptions. 111111111111 and 222222222222 anywhere; UUIDs are ignored; example.com/.net/.org/.invalid addresses and
#   git@ ssh remotes; under operator/labs/tests (fake fixtures) repeated-digit ids, 123456789012, 210987654321, the tag 202611291200 and the address b@x.com.
# Every step runs with AWS_*, TF_*, LAB_*, STUB_*, TEST_FILTER, LAYERS_DIR, FAULT_TARGETS_FILE, DAY_SH unset, and with CHECKPOINT_DISABLE=1 and
#   TF_CLI_CONFIG_FILE=/dev/null so terraform neither calls the checkpoint service nor reads ~/.terraformrc.
# A step that finds nothing to check (no files, no tests, no passed terraform tests, missing script or extra-scan file, unreadable file or a
#   NUL byte in a text file) is FAIL, never PASS. A tree without operator/labs and operator/content exits 2. run/contract/day use the scripts
#   of the tree in TRACK_AWS_DIR, not of this file's directory.
# Scope: syntax/json/yaml skip directories named out, work, .terraform, node_modules, .git. secrets skips .terraform, node_modules, .git and
#   every operator file matched by operator/.gitignore (by name pattern; no git is run), so labs/capstone/work IS scanned; extra files
#   always are. A failed step keeps its full log in operator/labs/out/track-STEP.log (gitignored).
# Scope notes: day09 checks only that the capstone files exist (it has no dayNN.md); the fault drills have no step of their own (they run in
#   "run" and day.sh). Known gaps of the link check (no repo file hits them): undefined reference links, spaces in a bare target, html
#   <a href>/<img>, multi-line targets, parenthesised titles, an unclosed fence hiding links, case-only differences (macOS ignores case),
#   directory#anchor, a wrong-length fence close and setext headings (false FAIL).
# Temp files live in one mktemp -d removed by a trap. Works on bash 3.2.
set -u
export LC_ALL=C
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
AWSD=${TRACK_AWS_DIR:-$(cd "$HERE/../../.." && pwd)}
O=$AWSD/operator
export OP_DIR=$O

SCRUB='^(AWS_|TF_|LAB_|STUB_|_VERIFIED)|^(TEST_FILTER|LAYERS_DIR|FAULT_TARGETS_FILE|DAY_SH|CHECKPOINT_DISABLE)$'
for _v in $(compgen -v | /usr/bin/grep -E "$SCRUB"); do unset "$_v"; done
unset _v
export AWS_EC2_METADATA_DISABLED=true AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null CHECKPOINT_DISABLE=1 TF_CLI_CONFIG_FILE=/dev/null
if [ -n "${TRACK_DEBUG_ENV:-}" ]; then
  _d=$(compgen -v | /usr/bin/grep -E "$SCRUB" | /usr/bin/grep -vxE 'AWS_EC2_METADATA_DISABLED|AWS_CONFIG_FILE|AWS_SHARED_CREDENTIALS_FILE|CHECKPOINT_DISABLE|TF_CLI_CONFIG_FILE')
  [ -z "$_d" ] && echo "env-clean" || echo "env-dirty: $_d"
fi

DAYS="00 01 02 03 04 05 06 07 08 10 11"
STEPS="run contract"
for _n in 00 01 02 03 04 05 06 07 08 09 10 11; do STEPS="$STEPS day$_n"; done
STEPS="$STEPS fmt tf-base tf-service tf-edge tf-xacct tf-partner links syntax json yaml secrets"

usage() { echo "usage: track.sh [--only STEP]... | --list   (steps: $STEPS)" >&2; exit 2; }
is_step() { case " $STEPS " in *" $1 "*) return 0 ;; esac; return 1; }

ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --list) for s in $STEPS; do echo "$s"; done; exit 0 ;;
    --only) [ $# -ge 2 ] || usage; is_step "$2" || { echo "track: unknown step '$2'" >&2; usage; }; ONLY="$ONLY $2"; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$ONLY" ] || ONLY=$STEPS
[ -d "$O/labs" ] && [ -d "$O/content" ] || { echo "track: $O is not an operator tree (needs labs/ and content/); set TRACK_AWS_DIR" >&2; exit 2; }

TMP=$(mktemp -d "${TMPDIR:-/tmp}/opslab-track.XXXXXX") || exit 2
trap 'rm -rf "$TMP"' EXIT

skip() { echo "$*" > "$CUR.skip"; return 77; }

# ---- file lists ----
# mklist OUT DIR FIND-TEST... : sorted files under DIR into OUT; FAIL (return 1) on a find error or an empty list.
# SKIPDIRS = directory names pruned besides .terraform node_modules .git
SKIPDIRS="out work"
mklist() {
  local out=$1 d=$2 n; shift 2
  local pr=( -name .terraform -o -name node_modules -o -name .git )
  for n in $SKIPDIRS; do pr+=( -o -name "$n" ); done
  find "$d" \( "${pr[@]}" \) -prune -o -type f \( "$@" \) -print 2>"$out.err" | sort > "$out"
  [ ! -s "$out.err" ] || { cat "$out.err"; return 1; }
  [ -s "$out" ] || { echo "nothing to check: no files matching $* under $d"; return 1; }
}
# run_script SCRIPT ARGS... : FAIL when the script of this tree is missing
run_script() { [ -f "$1" ] || { echo "missing script: $1"; return 1; }; /bin/bash "$@"; }

# ---- steps ----
step_run() { run_script "$O/labs/tests/run.sh"; }

step_contract() {
  local rc=0 l
  for l in base service edge xacct; do LAYERS_DIR=$O/labs/layers run_script "$O/labs/tests/contract.sh" "$l" || rc=1; done
  return $rc
}

step_day() {  # step_day NN
  local n=$1
  if [ "$n" = 09 ]; then
    local f rc=0
    for f in content/capstone.md labs/capstone/README.md labs/capstone/RUBRIC.md labs/capstone/SOLUTION.md labs/capstone/teardown.md labs/capstone/check.sh labs/day09/README.md; do
      if [ -s "$O/$f" ]; then echo "ok   $f"; else echo "FAIL missing or empty: $f"; rc=1; fi
    done
    return $rc
  fi
  run_script "$O/labs/tests/day.sh" "$n"
}

need_tf() { command -v terraform >/dev/null 2>&1 || { skip "terraform is not installed"; return 1; }; }

step_fmt() {
  need_tf || return 77
  mklist "$TMP/fmt.list" "$O" -name '*.tf' || return 1
  terraform fmt -check -recursive -diff "$O"
}

# step_tf RELDIR : copy the layer tree to a temp dir, init from the local provider directory, validate, test (>= 1 passed, 0 failed)
step_tf() {
  local rel=$1
  need_tf || return 77
  if [ -z "${TRACK_PLUGIN_DIR:-}" ]; then skip "TRACK_PLUGIN_DIR is not set (no provider directory, nothing is downloaded)"; return 77; fi
  if [ ! -d "$TRACK_PLUGIN_DIR" ]; then skip "TRACK_PLUGIN_DIR does not exist: $TRACK_PLUGIN_DIR"; return 77; fi
  [ -d "$O/labs/$rel" ] || { echo "no such directory: labs/$rel"; return 1; }
  ls "$O/labs/$rel"/*.tf >/dev/null 2>&1 || { echo "no .tf files in labs/$rel"; return 1; }
  [ -d "$O/labs/$rel/tests" ] || { echo "no tests directory in labs/$rel"; return 1; }
  local c=$TMP/tf-$$-$(echo "$rel" | tr '/' '_')
  mkdir -p "$c/labs/out"
  ( set -o pipefail; cd "$O" && tar -cf - --exclude=.terraform --exclude='*.tfstate' --exclude='*.tfstate.*' --exclude='*.tfvars' --exclude=node_modules labs/layers labs/capstone/partner | ( cd "$c" && tar -xf - ) ) || { echo "copy failed"; return 1; }
  local w=$c/labs/$rel W=${TRACK_WRAP:-} t
  [ ${#TMP} -le 60 ] || echo "note: TMPDIR is long (${#TMP} chars); the provider's unix socket path may exceed the OS limit and init/validate then fails with 'Failed to read any lines from plugin stdout'. Use a short TMPDIR."
  $W terraform -chdir="$w" init -backend=false -input=false -no-color -plugin-dir="$TRACK_PLUGIN_DIR" || { echo "init failed"; return 1; }
  $W terraform -chdir="$w" validate -no-color || return 1
  t=$($W terraform -chdir="$w" test -no-color 2>&1) || { echo "$t"; return 1; }
  echo "$t"
  printf '%s\n' "$t" | /usr/bin/grep -Eq 'Success! [1-9][0-9]* passed, 0 failed\.' || { echo "terraform test did not report at least one passed test and 0 failed"; return 1; }
}

step_syntax() {
  local f rc=0 n=0
  mklist "$TMP/sh.list" "$AWSD" -name '*.sh' || return 1
  while IFS= read -r f; do
    n=$((n+1))
    bash -n "$f" 2>&1 || { echo "syntax error: $f"; rc=1; }
  done < "$TMP/sh.list"
  echo "checked $n scripts"
  return $rc
}

step_json() {
  command -v jq >/dev/null 2>&1 || { skip "jq is not installed"; return 77; }
  local f rc=0 n=0
  mklist "$TMP/json.list" "$AWSD" -name '*.json' -o -name '*.json.example' || return 1
  while IFS= read -r f; do
    n=$((n+1))
    jq empty "$f" >/dev/null 2>&1 || { echo "invalid JSON: $f"; jq empty "$f" 2>&1 | head -2; rc=1; }
  done < "$TMP/json.list"
  echo "checked $n JSON files"
  return $rc
}

step_yaml() {
  local how= rb=
  for rb in ruby /usr/bin/ruby; do
    command -v "$rb" >/dev/null 2>&1 && "$rb" -ryaml -e 1 >/dev/null 2>&1 && { how=ruby; break; }
  done
  if [ -n "$how" ]; then :
  elif command -v python3 >/dev/null 2>&1 && python3 -c 'import yaml' >/dev/null 2>&1; then how=python3; fi
  [ -n "$how" ] || { skip "no YAML parser (ruby with yaml, or python3 with PyYAML)"; return 77; }
  local f rc=0 n=0
  mklist "$TMP/yaml.list" "$AWSD" -name '*.yml' -o -name '*.yaml' || return 1
  while IFS= read -r f; do
    n=$((n+1))
    if [ "$how" = ruby ]; then
      "$rb" -ryaml -e 'YAML.load_stream(File.read(ARGV[0]))' "$f" >/dev/null 2>"$TMP/y.err" || { echo "invalid YAML: $f"; head -2 "$TMP/y.err"; rc=1; }
    else
      python3 -c 'import sys,yaml; list(yaml.safe_load_all(open(sys.argv[1])))' "$f" >/dev/null 2>"$TMP/y.err" || { echo "invalid YAML: $f"; tail -2 "$TMP/y.err"; rc=1; }
    fi
  done < "$TMP/yaml.list"
  echo "checked $n YAML files with $how"
  return $rc
}

step_links() {
  command -v perl >/dev/null 2>&1 || { skip "perl is not installed"; return 77; }
  local list=$TMP/md.list
  find "$AWSD" \( -name .terraform -o -name node_modules -o -name .git -o -path "$AWSD/docs/superpowers" \) -prune -o -type f -name '*.md' -print | sort > "$list"
  [ -s "$list" ] || { echo "nothing to check: no .md files under $AWSD"; return 1; }
  cat > "$TMP/links.pl" <<'PERL'
use strict; use warnings; use utf8;
use File::Basename qw(dirname); use File::Spec; use Cwd qw(abs_path);
my $root = abs_path($ENV{TRACK_ROOT});
binmode(STDOUT, ':utf8');
my %slugs;  # file -> { slug => 1 }
sub slugs_of {
  my ($f) = @_;
  return $slugs{$f} if $slugs{$f};
  my %s; my %seen; my $fence = '';
  open(my $h, '<:encoding(UTF-8)', $f) or return ($slugs{$f} = {});
  while (my $l = <$h>) {
    chomp $l;
    if ($fence) { $fence = '' if $l =~ /^\s{0,3}\Q$fence\E{3,}\s*$/; next }
    if ($l =~ /^\s{0,3}(`{3,}|~{3,})/) { $fence = substr($1, 0, 1); next }
    while ($l =~ /<a\s+[^>]*?(?:name|id)=["']([^"']+)["']/gi) { $s{$1} = 1 }
    if ($l =~ /^\s{0,3}#{1,6}\s+(.*?)\s*#*\s*$/) {
      my $t = $1;
      $t =~ s/!?\[([^\]]*)\]\([^)]*\)/$1/g; $t =~ s/<[^>]+>//g; $t =~ s/[`*~]//g;
      my $g = lc $t; $g =~ s/[^\w\- ]//g; $g =~ s/ /-/g;
      my $n = $seen{$g}++; my $slug = $n ? "$g-$n" : $g;
      $s{$slug} = 1;
    }
  }
  close $h;
  return ($slugs{$f} = \%s);
}
my $bad = 0; my $files = 0; my $links = 0;
while (my $f = <STDIN>) {
  chomp $f; $files++;
  my $dir = dirname($f); my $fence = '';
  open(my $h, '<:encoding(UTF-8)', $f) or do { print "cannot read $f\n"; $bad++; next };
  my $ln = 0; my $incomment = 0;
  while (my $l = <$h>) {
    $ln++; chomp $l;
    if ($fence) { $fence = '' if $l =~ /^\s{0,3}\Q$fence\E{3,}\s*$/; next }
    if ($l =~ /^\s{0,3}(`{3,}|~{3,})/) { $fence = substr($1, 0, 1); next }
    $l =~ s/<!--.*?-->//g;
    if ($incomment) { if ($l =~ s/^.*?-->//) { $incomment = 0 } else { next } }
    if ($l =~ s/<!--.*$//) { $incomment = 1 }
    $l =~ s/(`+)[^`].*?\1//g;       # inline code
    my @t;
    while ($l =~ /\]\(\s*(<[^>]*>|[^)\s]+)(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)/g) { push @t, $1 }
    if ($l =~ /^\s{0,3}\[[^\]]+\]:\s*(<[^>]*>|\S+)/) { push @t, $1 }
    for my $t (@t) {
      $t =~ s/^<|>$//g;
      next if $t eq '' || $t =~ m{^[a-zA-Z][a-zA-Z0-9+.-]*:} || $t =~ m{^//};
      $links++;
      my ($p, $a) = split /#/, $t, 2;
      $p = '' unless defined $p;
      $p =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge;
      my $target = $p eq '' ? $f : ($p =~ m{^/} ? '' : File::Spec->catfile($dir, $p));
      if ($p =~ m{^/}) { print "$f:$ln: absolute link $t\n"; $bad++; next }
      if (!-e $target) { print "$f:$ln: broken link $t\n"; $bad++; next }
      my $abs = abs_path($target);
      if (!defined $abs || index($abs . '/', $root . '/') != 0) { print "$f:$ln: link outside the tree $t\n"; $bad++; next }
      if (defined $a && $a ne '' && -f $target && $target =~ /\.md$/i) {
        my $s = slugs_of($target);
        my $want = $a; $want =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge; $want = lc $want;
        if (!$s->{$want} && !$s->{$a}) { print "$f:$ln: bad anchor #$a in $t\n"; $bad++ }
      }
    }
  }
  close $h;
}
print "checked $links links in $files files\n";
exit($bad ? 1 : 0);
PERL
  TRACK_ROOT=$AWSD/.. perl "$TMP/links.pl" < "$list" | sed "s#$AWSD/##g"
  local rc=${PIPESTATUS[0]}
  [ "$rc" -eq 0 ]
}

step_secrets() {
  command -v perl >/dev/null 2>&1 || { skip "perl is not installed"; return 77; }
  local list=$TMP/scan.list f rc=0
  SKIPDIRS="" mklist "$list" "$O" -name '*' || return 1
  for f in ${TRACK_EXTRA_SCAN-README.md STRATEGY.md COST.md REFRESH_LOG.md}; do
    if [ -f "$AWSD/$f" ]; then echo "$AWSD/$f" >> "$list"; else echo "extra scan file missing: $f"; rc=1; fi
  done
  cat > "$TMP/secrets.pl" <<'PERL'
use strict; use warnings;
my ($tests, $op) = ($ENV{TRACK_TESTS_DIR}, $ENV{TRACK_OP_DIR});
my %ok = map { $_ => 1 } qw(111111111111 222222222222);
my %fx = map { $_ => 1 } qw(123456789012 210987654321 202611291200);
my $bad = 0; my $n = 0; my $bin = 0;
sub rep { my ($f, $ln, $what) = @_; print "$f:$ln: $what\n"; $bad++ }
# operator/.gitignore: last matching rule wins; a pattern with a slash is anchored at operator/, one without matches any name
my @rules;
if (open(my $g, '<', "$op/.gitignore")) {
  while (my $p = <$g>) {
    chomp $p; $p =~ s/\s+$//; next if $p eq '' || $p =~ /^#/;
    my $neg = ($p =~ s/^!//) ? 1 : 0; my $dir = ($p =~ s{/$}{}) ? 1 : 0; my $anch = ($p =~ m{/}) ? 1 : 0; $p =~ s{^/}{};
    my $re = ''; while ($p =~ /\G(\*\*\/|\*\*|\*|\?|.)/gs) { my $t = $1; $re .= $t eq '**/' ? '(?:.*/)?' : $t eq '**' ? '.*' : $t eq '*' ? '[^/]*' : $t eq '?' ? '[^/]' : quotemeta($t); }
    $re = ($anch ? '^' : '(?:^|/)') . $re . ($dir ? '(?:/|$)' : '(?:$|/)');
    push @rules, [qr/$re/, $neg];
  }
}
sub ignored { my $rel = shift; my $ig = 0; for my $r (@rules) { $ig = $r->[1] ? 0 : 1 if $rel =~ $r->[0] } return $ig }
while (my $f = <STDIN>) {
  chomp $f;
  if (index($f, "$op/") == 0) { next if ignored(substr($f, length($op) + 1)) }
  my $data;
  if (-r $f && open(my $h, '<', $f)) { local $/; binmode $h; $data = <$h>; close $h }
  if (!defined $data) { rep($f, 0, "unreadable file"); next }
  if (index($data, "\0") >= 0) {
    if ($f =~ /\.(?:md|sh|tf|tfvars|hcl|json|ya?ml|txt|example|py|js|ts|go|env|toml|cfg|ini)$/) { rep($f, 0, "NUL byte in a text file (not scanned)") } else { $bin++ }
    next;
  }
  $n++;
  my $fixture = index($f, $tests) == 0;
  my $ln = 0;
  for my $l (split /\n/, $data) {
    $ln++;
    my $c = $l;
    $c =~ s/\xe2\x80[\x8b-\x8d]|\xef\xbb\xbf//g;
    $c =~ s/\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b//g;
    while ($c =~ /(?<![0-9])([0-9]{12})(?![0-9])/g) {
      my $d = $1;
      next if $ok{$d};
      next if $fixture && ($d =~ /^(\d)\1{11}$/ || $fx{$d} || $d =~ /^0{11}\d$/);
      rep($f, $ln, "account id like a real one (12 digits, masked " . substr($d, 0, 2) . "..." . substr($d, -2) . ")");
    }
    while ($c =~ /(?<![0-9-])([0-9]{4})-([0-9]{4})-([0-9]{4})(?![0-9-])/g) {
      my $d = "$1$2$3"; next if $ok{$d} || ($fixture && ($d =~ /^(\d)\1{11}$/ || $fx{$d}));
      rep($f, $ln, "account id like a real one, dashed 4-4-4");
    }
    rep($f, $ln, "access key pattern (AKIA/ASIA/AIDA/AROA + 16)") if $c =~ /\b(?:AKIA|ASIA|AIDA|AROA)[0-9A-Z]{16}\b/;
    rep($f, $ln, "secret access key assignment") if $c =~ /(?:secret_?access_?key|secret_key)["']?\s*[=:]\s*["']?[A-Za-z0-9\/+=]{30,}/i;
    rep($f, $ln, "session token assignment") if $c =~ /session_?token["']?\s*[=:]\s*["']?[A-Za-z0-9\/+=]{60,}/i;
    rep($f, $ln, "GitHub token") if $c =~ /\bgh[pousr]_[A-Za-z0-9]{36,}\b/;
    rep($f, $ln, "private key block") if $c =~ /-----BEGIN [A-Z ]*PRIVATE KEY-----/;
    while ($c =~ /([A-Za-z0-9._%+-]+)@([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,})/g) {
      my ($u, $dom) = ($1, lc $2);
      next if $u eq 'git';
      next if $dom =~ /(?:^|\.)example\.(?:com|net|org)$/ || $dom =~ /\.invalid$/;
      next if $fixture && "$u\@$dom" eq 'b@x.com';
      rep($f, $ln, "email address ($u at $dom)");
    }
    rep($f, $ln, "absolute user path") if $c =~ /\/Users\/[A-Za-z0-9._-]/ || (!$fixture && $c =~ /\/home\/[A-Za-z0-9._-]/);
  }
}
print "scanned $n files, $bin binary files skipped\n";
$bad++ if $n == 0;
exit($bad ? 1 : 0);
PERL
  TRACK_OP_DIR=$O TRACK_TESTS_DIR="$O/labs/tests/" perl "$TMP/secrets.pl" < "$list" | sed "s#$AWSD/##g"
  [ "${PIPESTATUS[0]}" -eq 0 ] && return $rc
  return 1
}

# ---- runner ----
npass=0; nfail=0; nskip=0
for s in $ONLY; do
  CUR=$TMP/$s; : > "$CUR.log"
  case "$s" in
    run) step_run ;;
    contract) step_contract ;;
    day*) step_day "${s#day}" ;;
    fmt) step_fmt ;;
    tf-base) step_tf layers/base ;;
    tf-service) step_tf layers/service ;;
    tf-edge) step_tf layers/edge ;;
    tf-xacct) step_tf layers/xacct ;;
    tf-partner) step_tf capstone/partner ;;
    links) step_links ;;
    syntax) step_syntax ;;
    json) step_json ;;
    yaml) step_yaml ;;
    secrets) step_secrets ;;
  esac > "$CUR.log" 2>&1
  rc=$?
  case $rc in
    0) npass=$((npass+1)); echo "PASS $s" ;;
    77) nskip=$((nskip+1)); echo "SKIP $s: $(cat "$CUR.skip" 2>/dev/null || echo 'cannot run')" ;;
    *) nfail=$((nfail+1)); echo "FAIL $s"
       lg=$O/labs/out/track-$s.log
       if mkdir -p "$O/labs/out" 2>/dev/null && cp "$CUR.log" "$lg" 2>/dev/null; then echo "    log kept: $lg"; fi
       if /usr/bin/grep -q '^FAIL' "$CUR.log"; then /usr/bin/grep -A8 '^FAIL' "$CUR.log" | head -n 80 | sed 's/^/    /'; tail -n 3 "$CUR.log" | sed 's/^/    /'
       else tail -n 60 "$CUR.log" | sed 's/^/    /'; fi ;;
  esac
done
echo "---- $npass passed, $nfail failed, $nskip skipped"
if [ "$nfail" -gt 0 ]; then echo "FAIL"; exit 1
elif [ "$nskip" -gt 0 ]; then echo "PASS WITH SKIPS"; exit 0
else echo "PASS"; exit 0; fi
