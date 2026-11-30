#!/usr/bin/env bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
G=/usr/bin/grep
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
mkdir "$T/bin"
cat > "$T/bin/aws" <<FAKE
#!/bin/sh
echo "\$*" >> "$T/aws.log"
case "\$*" in *get-caller-identity*) echo '{"Account":"000000001234"}' ;; *) echo '{}' ;; esac
FAKE
chmod +x "$T/bin/aws"
export PATH="$T/bin:$PATH"

bash "$here/inventory.sh" --fixtures "$here/fixtures" --out "$T/out" > "$T/stdout" 2>&1 && ok "fixture run exits 0" || bad "fixture run"
[ ! -e "$T/aws.log" ] && ok "fixture mode never called aws" || bad "aws was called offline"
while read -r c r; do
  $G -qF "\"$c\",\"$r\"," "$T/out/risks.csv" && ok "$r fires on $c" || bad "$r on $c"
done <<'LIST'
orders-s3-sink K271
orders-s3-sink NO_LOGS
orders-s3-sink TOLERANCE_NO_DLQ
orders-s3-sink AUTOSCALED
orders-s3-sink SHARED_ROLE
cdc-pg-source NO_OFFSET_TOPIC
clickstream-source NO_OFFSET_TOPIC
audit-sink-failed PLAINTEXT_OR_NOAUTH
audit-sink-failed STATE_NOT_RUNNING
payments-jdbc-sink RELOAD_DEFAULT
legacy-ghost DESCRIBE_FAILED
LIST
for nc in "payments-jdbc-sink\",\"TOLERANCE_NO_DLQ" "clickstream-source\",\"RELOAD_DEFAULT" "metrics-source-clean"; do
  $G -qF "\"$nc" "$T/out/risks.csv" && bad "unexpected risk $nc" || ok "no risk row for $nc"
done
$G -qF "'=shared-dev" "$T/out/clusters.csv" && ok "formula-like cluster name is prefixed" || bad "csv prefix"
$G -rqF FIXTURE-SECRET "$T/out" "$T/stdout" && bad "secret leaked" || ok "secret appears nowhere in OUT or stdout"

INVENTORY_LIB=1 PROFILE=p REGION=r bash -c ". '$here/inventory.sh'; aws_ro ec2 terminate-instances" > /dev/null 2>&1
[ $? -eq 3 ] && ok "disallowed verb exits 3" || bad "disallowed verb"
$G -q ec2 "$T/aws.log" 2>/dev/null && bad "ec2 reached aws" || ok "disallowed verb never reached aws"
bash "$here/inventory.sh" --profile p --region r --expect-account 9999 --out "$T/live1" > /dev/null 2>&1
[ $? -ne 0 ] && [ ! -e "$T/live1/connectors.csv" ] && ok "wrong account stops before any output" || bad "wrong account"
mkdir -p "$T/noauth"; printf '#!/bin/sh\nexit 255\n' > "$T/noauth/aws"; chmod +x "$T/noauth/aws"
PATH="$T/noauth:$PATH" bash "$here/inventory.sh" --profile p --region r --expect-account 0000 --out "$T/live0" > /dev/null 2>&1
[ $? -eq 4 ] && [ ! -e "$T/live0/connectors.csv" ] && ok "no login stops, even for 0000" || bad "no login"
bash "$here/inventory.sh" --profile p --region r --expect-account 1234 --out "$T/live2" > /dev/null 2>&1 \
  && [ "$(wc -l < "$T/live2/connectors.csv")" -eq 1 ] && ok "right account, empty lists: headers only" || bad "live empty run"
if $G -v -e 'sts get-caller-identity' -e 'kafka list-clusters-v2' -e 'kafkaconnect list-' "$T/aws.log" | $G -q .; then bad "unexpected verb in aws.log"; else ok "live run used only allowed verbs"; fi
exit $fail
