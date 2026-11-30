# provider_blocks.awk : print the first problem with the provider "aws" blocks of one .tf file (nothing = fine).
# A small HCL tokenizer: comments, strings (with ${} nesting) and heredocs never count as attributes.
# Known limits, accepted: a block is taken for account B when it mentions profile_b or account_b_id anywhere, so a B
# block written only with locals or literal ids is not recognised (its alias is then free, and B resources behind
# another alias are not counted when B is off), and an A block that mentions account_b_id is asked to be `partner`.
# Used by learner_provider_guard in days.sh. BSD awk and gawk.
{ src = src $0 "\n" }
function str(   v, c, n) { # p is after the opening quote; returns the raw text, p after the closing quote
  v = ""
  while (p <= len) {
    c = substr(src, p, 1)
    if (c == "\\") { v = v substr(src, p, 2); p += 2; continue }
    if (c == "\"") { p++; return v }
    if (c == "$" || c == "%") {
      if (substr(src, p, 3) == c c "{") { v = v substr(src, p, 3); p += 3; continue }
      if (substr(src, p, 2) == c "{") { v = v "${"; p += 2; v = v interp(); continue }
    }
    if (c == "\n") line++
    v = v c; p++
  }
  broken = 1; return v
}
function interp(   v, c, dep) {
  v = ""; dep = 1
  while (p <= len) {
    c = substr(src, p, 1); p++
    if (c == "\"") { v = v "\"" str(); continue }
    if (c == "{") dep++
    if (c == "}") { dep--; if (dep == 0) return v "}" }
    if (c == "\n") line++
    v = v c
  }
  broken = 1; return v
}
function heredoc(   tag, e, l) {
  if (!match(substr(src, p), /^<<-?[A-Za-z_][A-Za-z0-9_-]*[ \t\r]*\n/)) return 0
  tag = substr(src, p, RLENGTH); gsub(/[<\n\r \t]/, "", tag); sub(/^-/, "", tag)
  p += RLENGTH; line++
  while (p <= len) {
    e = index(substr(src, p), "\n"); l = substr(src, p, e - 1); p += e; line++
    gsub(/[ \t\r]/, "", l)
    if (l == tag) return 1
  }
  broken = 1; return 1
}
function tok(k, v) { n++; K[n] = k; V[n] = v; L[n] = line }
function report(m) { if (msg == "") msg = m }
END {
  len = length(src); p = 1; line = 1; n = 0
  while (p <= len && !broken) {
    c = substr(src, p, 1); two = substr(src, p, 2)
    if (c == "#" || two == "//") { while (p <= len && substr(src, p, 1) != "\n") p++; continue }
    if (two == "/*") {
      e = index(substr(src, p + 2), "*/"); if (!e) { broken = 1; break }
      t = substr(src, p, e + 3); line += gsub(/\n/, "", t); p += e + 3; continue
    }
    if (two == "<<" && heredoc()) { tok("S", "heredoc"); tok("N", ""); continue }
    if (c == "\"") { p++; l0 = line; v = str(); tok("S", v); L[n] = l0; continue }
    if (c == "\n") { tok("N", ""); line++; p++; continue }
    if (c ~ /[ \t\r]/) { p++; continue }
    if (two == "==" || two == "=>" || two == "!=" || two == "<=" || two == ">=") { tok("O", two); p += 2; continue }
    if (c ~ /[A-Za-z_]/) {
      match(substr(src, p), /^[A-Za-z_][A-Za-z0-9_.-]*/); tok("W", substr(src, p, RLENGTH)); p += RLENGTH; continue
    }
    tok("O", c); p++
  }
  if (broken) { print "unbalanced quotes, comments or heredocs"; exit 0 }
  dep = 0; inp = 0
  for (i = 1; i <= n; i++) {
    if (K[i] == "O" && (V[i] == "{" || V[i] == "[" || V[i] == "(")) {
      if (dep == 0 && V[i] == "{" && i > 2 && (K[i-1] == "S" || K[i-1] == "W") && V[i-1] == "aws" && K[i-2] == "W" && V[i-2] == "provider") {
        inp = 1; start = L[i-2]; prof = 0; pin = 0; ali = ""; b = 0
      }
      dep++; continue
    }
    if (K[i] == "O" && (V[i] == "}" || V[i] == "]" || V[i] == ")")) {
      dep--
      if (dep < 0) { report("line " L[i] ": unbalanced brackets"); break }
      if (dep == 0 && inp) {
        inp = 0; who = "provider \"aws\" at line " start (ali == "" ? "" : " (alias " ali ")")
        if (!prof) report(who " sets no profile")
        else if (!pin) report(who " sets no allowed_account_ids")
        else if (b && ali != "partner") report(who " is for account B but is not called partner")
      }
      continue
    }
    if (!inp) continue
    if ((K[i] == "W" || K[i] == "S") && V[i] ~ /(profile_b|account_b_id)/) b = 1
    if (dep == 1 && K[i] == "W" && K[i+1] == "O" && V[i+1] == "=" && (K[i-1] == "N" || (K[i-1] == "O" && V[i-1] == "{"))) {
      empty = (K[i+2] == "W" && V[i+2] == "null") || (K[i+2] == "S" && V[i+2] == "") || (K[i+2] == "O" && V[i+2] == "[" && K[i+3] == "O" && V[i+3] == "]")
      if (V[i] == "profile" && !empty) prof = 1
      if (V[i] == "allowed_account_ids" && !empty) pin = 1
      if (V[i] == "alias") ali = V[i+2]
    }
  }
  if (dep > 0) report("unbalanced brackets")
  if (msg != "") print msg
}
