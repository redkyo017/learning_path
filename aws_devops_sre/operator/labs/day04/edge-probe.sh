#!/usr/bin/env bash
# Day 4 read-only helper for the edge layer. Describe/get/list calls plus curl and dig against your own
# distribution. It changes nothing in AWS.
#
#   edge-probe.sh status            distribution state, origin, behaviours and their policy ids, viewer certificate
#   edge-probe.sh wait              poll until the distribution Status is Deployed (about 20 minutes at most)
#   edge-probe.sh certs             ACM certificates in us-east-1 and in the lab Region, with dates and validation records
#   edge-probe.sh dns               zone walk (public or private, NS match), then for BOTH certificates (us-east-1 and regional) the
#                                   validation CNAME, a TXT clash, an appended-domain copy and DNSSEC (needs a domain and dig)
#   edge-probe.sh headers PATH [N]  N requests (default 4, 2 s apart) to https://<distribution>PATH: status, X-Cache, Age, Cache-Control, POP, body
#   edge-probe.sh echo [XFF]        GET /echo through CloudFront; optional fake X-Forwarded-For value; prints host and forwarding headers
#   edge-probe.sh direct            request to the ALB DNS name from your machine, around CloudFront: port 80 without a domain, 443 (-k) with one.
#                                   exit 0 = no answer (timeout), 1 = the ALB answered or refused (host reached), 2 = could not tell
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"
# shellcheck source=../lib/days.sh
. "$HERE/../lib/days.sh"

usage() {
  cat <<'EOT'
usage: edge-probe.sh status | wait | certs | dns | headers PATH [N] | echo [XFF] | direct
Read-only. Run from aws_devops_sre/operator/labs. Needs the edge layer applied (./up.sh day4).
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -ge 1 ] || { usage >&2; exit 2; }
cmd=$1; shift
case "$cmd" in
  status|wait|certs|dns|direct) [ $# -eq 0 ] || { usage >&2; exit 2; } ;;
  headers) [ $# -ge 1 ] && [ $# -le 2 ] || { usage >&2; exit 2; } ;;
  echo) [ $# -le 1 ] || { usage >&2; exit 2; } ;;
  *) usage >&2; exit 2 ;;
esac

load_env
lab_clean_env
require_region
require_account A

edge_out() { # edge_out NAME -> value, dies when the layer cannot be read or the output is null
  local v
  v=$(tf_out edge "$1") || exit 1
  [ "$v" != null ] || die "edge output '$1' is null: run ./up.sh day4 first."
  printf '%s' "$v"
}

case "$cmd" in
  status)
    id=$(edge_out distribution_id) || exit 1
    aws_a cloudfront get-distribution --id "$id" --output json --query '{Status:Distribution.Status,Enabled:Distribution.DistributionConfig.Enabled,Domain:Distribution.DomainName,Aliases:Distribution.DistributionConfig.Aliases.Items,Origins:Distribution.DistributionConfig.Origins.Items[].{Domain:DomainName,Protocol:CustomOriginConfig.OriginProtocolPolicy,VpcOrigin:VpcOriginConfig.VpcOriginId},Default:Distribution.DistributionConfig.DefaultCacheBehavior.{CachePolicy:CachePolicyId,OriginRequestPolicy:OriginRequestPolicyId,Viewer:ViewerProtocolPolicy},Ordered:Distribution.DistributionConfig.CacheBehaviors.Items[].{Path:PathPattern,CachePolicy:CachePolicyId,OriginRequestPolicy:OriginRequestPolicyId},Certificate:Distribution.DistributionConfig.ViewerCertificate.{DefaultCert:CloudFrontDefaultCertificate,Acm:ACMCertificateArn,MinProtocol:MinimumProtocolVersion}}' || exit 1
    ;;
  wait)
    id=$(edge_out distribution_id) || exit 1
    i=0
    while [ "$i" -lt 60 ]; do
      st=$(aws_a cloudfront get-distribution --id "$id" --query 'Distribution.Status' --output text) || exit 1
      echo "$(date '+%H:%M:%S') status: $st"
      [ "$st" != Deployed ] || { ok "distribution $id is Deployed"; exit 0; }
      i=$((i+1)); sleep 20
    done
    die "still not Deployed after 20 minutes; look again later with: ./day04/edge-probe.sh status"
    ;;
  certs)
    fail=0
    for scope in use1 regional; do
      echo "== ACM $scope"
      if [ "$scope" = use1 ]; then
        arns=$(aws_use1 acm list-certificates --query 'CertificateSummaryList[].CertificateArn' --output text) || { echo "  COULD NOT READ"; fail=1; continue; }
      else
        arns=$(aws_a acm list-certificates --query 'CertificateSummaryList[].CertificateArn' --output text) || { echo "  COULD NOT READ"; fail=1; continue; }
      fi
      if [ -z "$arns" ] || [ "$arns" = None ]; then echo "  (none)"; continue; fi
      for arn in $arns; do
        if [ "$scope" = use1 ]; then
          aws_use1 acm describe-certificate --certificate-arn "$arn" --output json --query 'Certificate.{Domain:DomainName,Status:Status,Type:Type,NotBefore:NotBefore,NotAfter:NotAfter,Renewal:RenewalEligibility,InUseBy:InUseBy,Validation:DomainValidationOptions[].{Name:ResourceRecord.Name,Value:ResourceRecord.Value,State:ValidationStatus}}' || fail=1
        else
          aws_a acm describe-certificate --certificate-arn "$arn" --output json --query 'Certificate.{Domain:DomainName,Status:Status,Type:Type,NotBefore:NotBefore,NotAfter:NotAfter,Renewal:RenewalEligibility,InUseBy:InUseBy,Validation:DomainValidationOptions[].{Name:ResourceRecord.Name,Value:ResourceRecord.Value,State:ValidationStatus}}' || fail=1
        fi
      done
    done
    [ "$fail" = 0 ] || exit 1
    ;;
  dns)
    [ -n "$DOMAIN_NAME" ] || die "DOMAIN_NAME is empty in lab.env: this check needs a domain (see the no-domain variant in the day file)."
    command -v dig >/dev/null 2>&1 || die "dig not found on PATH"
    command -v jq >/dev/null 2>&1 || die "jq not found on PATH"
    fail=0
    norm() { tr 'A-Z' 'a-z' | sed 's/\.$//'; }
    DSTAT=
    dstat() { # dstat DIGARGS... : sets DSTAT (NOERROR, NXDOMAIN, SERVFAIL ...); returns 1 when dig itself could not run (timeout, blocked resolver)
      local o
      DSTAT=
      o=$(dig +time=3 +tries=1 +noall +comments "$@" 2>/dev/null) || return 1
      DSTAT=$(printf '%s\n' "$o" | sed -n 's/.*status: \([A-Z]*\).*/\1/p' | sed -n 1p)
    }
    # 1. the hosted zone that holds the records: the longest suffix of DOMAIN_NAME that is a zone in this account
    zones=$(aws_a route53 list-hosted-zones --query 'HostedZones[].[Id,Name,Config.PrivateZone]' --output text) || die "could not list hosted zones"
    cand=$DOMAIN_NAME; pub_id=; priv_found=; zone=
    while [ -n "$cand" ]; do
      while IFS=$'\t' read -r zid zname zpriv; do
        [ -n "$zid" ] || continue
        [ "$(printf '%s' "$zname" | norm)" = "$cand" ] || continue
        case "$zpriv" in True|true) [ -n "$priv_found" ] || priv_found=$cand ;; *) pub_id=${zid##*/}; zone=$cand ;; esac
      done <<EOZ
$zones
EOZ
      [ -z "$pub_id" ] || break    # a private zone at a lower name is skipped: keep walking up to a public one
      case "$cand" in *.*) cand=${cand#*.} ;; *) cand= ;; esac
    done
    echo "== hosted zone for $DOMAIN_NAME"
    if [ -z "$pub_id" ]; then
      if [ -n "$priv_found" ]; then echo "  FAIL: only a PRIVATE zone '$priv_found' holds this name. ACM cannot validate through a private zone: the records must be in a public zone."
      else echo "  FAIL: no hosted zone in this account for $DOMAIN_NAME or any parent name."; fi
      exit 1
    fi
    echo "  public zone $zone ($pub_id)"
    [ -z "$priv_found" ] || echo "  note: private zone $priv_found exists too; ACM does not use it, validation records go in the public zone"
    # 2. delegation: the NS records the world sees must equal the NS records of that zone
    ns_aws=$(aws_a route53 list-resource-record-sets --hosted-zone-id "$pub_id" --query "ResourceRecordSets[?Type=='NS' && Name=='$zone.'].ResourceRecords[].Value" --output text) || die "could not read the zone's NS records"
    ns_dig=$(dig +time=3 +tries=1 +short NS "$zone") || { echo "  COULD NOT RUN dig NS $zone"; ns_dig=; fail=1; }
    a=$(printf '%s\n' "$ns_aws" | tr '\t' '\n' | norm | sed '/^$/d' | sort); b=$(printf '%s\n' "$ns_dig" | norm | sed '/^$/d' | sort)
    if [ -n "$a" ] && [ "$a" = "$b" ]; then echo "  delegation OK: the NS records the internet sees are this zone's"
    else echo "  DELEGATION MISMATCH. zone NS: $(printf '%s' "$a" | tr '\n' ' ') / dig NS $zone: $(printf '%s' "$b" | tr '\n' ' ')"; fail=1; fi
    # 3. both certificates
    ncerts=0
    for scope in use1 regional; do
      echo "== ACM $scope"
      if [ "$scope" = use1 ]; then arns=$(aws_use1 acm list-certificates --query 'CertificateSummaryList[].CertificateArn' --output text) || { echo "  COULD NOT READ"; fail=1; continue; }
      else arns=$(aws_a acm list-certificates --query 'CertificateSummaryList[].CertificateArn' --output text) || { echo "  COULD NOT READ"; fail=1; continue; }; fi
      if [ -z "$arns" ] || [ "$arns" = None ]; then echo "  (none)"; continue; fi
      ncerts=$((ncerts+1))
      for arn in $arns; do
        if [ "$scope" = use1 ]; then js=$(aws_use1 acm describe-certificate --certificate-arn "$arn" --output json) || { echo "  COULD NOT READ $arn"; fail=1; continue; }
        else js=$(aws_a acm describe-certificate --certificate-arn "$arn" --output json) || { echo "  COULD NOT READ $arn"; fail=1; continue; }; fi
        echo "  $(printf '%s' "$js" | jq -r '.Certificate | "\(.DomainName)  status \(.Status)"')"
        recs=$(printf '%s' "$js" | jq -r '.Certificate.DomainValidationOptions[]? | select(.ResourceRecord != null) | [.ResourceRecord.Name, .ResourceRecord.Value] | @tsv') || { echo "  could not parse the certificate"; fail=1; continue; }
        while IFS=$'\t' read -r rname rvalue; do
          [ -n "$rname" ] || continue
          echo "  record $rname"
          got=$(dig +time=3 +tries=1 +short CNAME "$rname") || { echo "    COULD NOT RUN dig"; fail=1; continue; }
          if [ -z "$got" ]; then echo "    CNAME: EMPTY (absent, misspelled or in a zone nobody asks)"; fail=1
          elif [ "$(printf '%s' "$got" | norm)" = "$(printf '%s' "$rvalue" | norm)" ]; then echo "    CNAME: OK"
          else echo "    CNAME: DIFFERENT value: $got"; fail=1; fi
          # a TXT query at a name that holds a CNAME also prints the CNAME: count only records of type TXT
          txtout=$(dig +time=3 +tries=1 +noall +answer TXT "$rname") || { echo "    COULD NOT RUN dig TXT"; fail=1; continue; }
          # only a TXT record OWNED by the validation name itself clashes: one owned by the CNAME's target (or any other name) does not
          owner=$(printf '%s' "$rname" | norm)
          txt=$(printf '%s\n' "$txtout" | awk -v q="$owner" '{ o = tolower($1); sub(/\.$/, "", o); if ($4 == "TXT" && o == q) print }')
          if [ -n "$txt" ]; then echo "    TXT at the same name: yes, a TXT record and a CNAME cannot share a name (remove the TXT record, never the CNAME)"; fail=1; else echo "    TXT at the same name: none"; fi
          app=$(dig +time=3 +tries=1 +short CNAME "${rname%.}.$zone") || { echo "    COULD NOT RUN dig (appended copy)"; fail=1; continue; }
          if [ -z "$app" ]; then echo "    appended-domain copy: none"
          elif [ "$(printf '%s' "$app" | norm)" = "$(printf '%s' "$rvalue" | norm)" ]; then echo "    APPENDED: the name with the zone appended again answers with the validation value: your DNS provider added the domain twice"; fail=1
          else echo "    appended-domain copy: answers something else ($app): probably a wildcard record, not the validation record; ignore"; fi
          if ! dstat @8.8.8.8 CNAME "$rname"; then echo "    COULD NOT RUN dig @8.8.8.8 (resolver blocked or timing out): DNSSEC and NXDOMAIN not checked"; fail=1; continue; fi
          s1=$DSTAT
          if [ "$s1" = SERVFAIL ]; then
            if ! dstat @8.8.8.8 +cd CNAME "$rname"; then echo "    COULD NOT RUN dig @8.8.8.8 +cd"; fail=1; continue; fi
            s2=$DSTAT
            if [ "$s2" = NOERROR ]; then echo "    DNSSEC: SERVFAIL, but NOERROR with +cd: DNSSEC validation is failing for this zone"; fail=1; else echo "    DNSSEC: SERVFAIL with and without +cd (status with +cd: ${s2:-unknown})"; fail=1; fi
          elif [ "$s1" = NXDOMAIN ]; then echo "    resolver status: NXDOMAIN (the name does not exist for the resolver)"; fail=1
          else echo "    resolver status: ${s1:-unknown}"; fi
        done <<EOR
$recs
EOR
      done
    done
    if [ "$ncerts" = 0 ] && [ "$fail" = 0 ]; then echo "FAIL: nothing to check: no certificate in us-east-1 or in $REGION. Run ./up.sh day4 first (a domain creates both)."; exit 1; fi
    [ "$fail" = 0 ] || exit 1
    ;;
  headers)
    path=$1; n=${2:-4}
    case "$path" in /*) ;; *) die "PATH must start with /" ;; esac
    case "$n" in ''|*[!0-9]*) die "N must be a number of 1 or more" ;; esac
    [ "$n" -ge 1 ] || die "N must be 1 or more"
    command -v curl >/dev/null 2>&1 || die "curl not found"
    dom=$(edge_out distribution_domain) || exit 1
    pause=${EDGE_PROBE_SLEEP:-2}
    i=1; bad=0
    while [ "$i" -le "$n" ]; do
      echo "--- request $i  $(date '+%H:%M:%S')  https://$dom$path"
      out=$(curl -s -i --max-time 20 "https://$dom$path") || { echo "  curl failed (exit $?)"; exit 1; }
      shown=$(printf '%s\n' "$out" | tr -d '\r' | /usr/bin/grep -i -E '^(HTTP|x-cache:|age:|cache-control:|x-amz-cf-pop:|\{)')
      if [ -z "$shown" ]; then echo "  no status line in the answer: not an HTTP response"; bad=1; else printf '%s\n' "$shown"; fi
      i=$((i+1))
      if [ "$i" -le "$n" ]; then sleep "$pause"; fi
    done
    [ "$bad" = 0 ] || exit 1
    ;;
  echo)
    command -v curl >/dev/null 2>&1 || die "curl not found"
    dom=$(edge_out distribution_domain) || exit 1
    if [ $# -ge 1 ]; then
      body=$(curl -s --max-time 20 -H "X-Forwarded-For: $1" "https://$dom/echo") || die "curl failed"
    else
      body=$(curl -s --max-time 20 "https://$dom/echo") || die "curl failed"
    fi
    [ -n "$body" ] || die "empty answer from https://$dom/echo (is the origin attached? ./day04/edge-probe.sh status)"
    printf '%s\n' "$body" | jq '{client_ip, remote_addr, host, forwarded_for: .headers["X-Forwarded-For"], via: .headers["Via"], cloudfront_headers: (.headers | with_entries(select(.key | test("^Cloudfront|^X-Amz-Cf"; "i"))))}' || die "the answer was not JSON (a 502 or 504 page?): $body"
    if printf '%s' "$body" | jq -e '(.headers["X-Forwarded-For"] // [""] | join(",")) | test(":")' >/dev/null 2>&1; then
      echo "note: an entry with ':' is an IPv6 address (the distribution has IPv6 enabled); count entries, not dots."
    fi
    ;;
  direct)
    command -v curl >/dev/null 2>&1 || die "curl not found"
    alb=$(tf_out service alb_dns_name) || exit 1
    [ "$alb" != null ] || die "the service layer has no ALB: run ./up.sh day4 first."
    if [ -n "$DOMAIN_NAME" ]; then
      url=https://$alb/healthz
      res=$(curl -s -k -o /dev/null --connect-timeout 6 --max-time 8 -w '%{http_code} %{time_connect}' "$url"); crc=$?
    else
      url=http://$alb/healthz
      res=$(curl -s -o /dev/null --connect-timeout 6 --max-time 8 -w '%{http_code} %{time_connect}' "$url"); crc=$?
    fi
    code=${res%% *}; tc=${res#* }
    echo "direct $url from your machine: curl exit $crc, HTTP code '$code', time_connect '$tc'"
    # time_connect is 0 unless the TCP connection was made: nonzero means the port is open, whatever else happened
    opened=$(awk -v t="$tc" 'BEGIN { print (t + 0 > 0) ? 1 : 0 }')
    if [ "$opened" = 1 ] && [ "$crc" != 0 ]; then echo "CONNECTED (time_connect $tc) but curl exit $crc: the port is OPEN to you. A drop would never connect."; exit 1; fi
    case "$crc" in
      0) echo "REACHABLE: the ALB answered (HTTP $code) without CloudFront. Its security group admits more than the CloudFront prefix list."; exit 1 ;;
      28) echo "OK: no connection within the timeout (curl 28). A security group or NACL drop shows exactly like this."; exit 0 ;;
      7) echo "REFUSED (curl 7): something sent a reset. That does not prove the ALB itself was reached (a filter in between can also reset); compare with the security group before you conclude."; exit 1 ;;
      6) echo "COULD NOT TELL (curl 6): the ALB name did not resolve from here."; exit 2 ;;
      *) echo "COULD NOT TELL: curl exit $crc."; exit 2 ;;
    esac
    ;;
esac
