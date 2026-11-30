# Tests for labs/day10/gitops.sh. Sourced by run.sh; sandbox with stub kind, kubectl, helm and git. Nothing here touches a real cluster.
G10=$LABS_DIR/day10/gitops.sh

d10_setup() {
  export DAY10_OUT="$SB/out/day10" DAY10_APP_DIR="$SB/app"
  mkdir -p "$SB/app"; : > "$SB/app/Dockerfile"
  : > "$STUB_LOG.k8s"; export STUB_KIND_CLUSTERS=opslab-gitops
  cat > "$SB/bin/kind" <<'EOS'
#!/bin/bash
echo "kind $*" >> "${STUB_LOG}.k8s"
case "$1 $2" in
  "get clusters") printf '%s\n' ${STUB_KIND_CLUSTERS:-} ;;
esac
[ "${STUB_KIND_FAIL:-}" = "$1" ] && { echo "kind: $1 failed" >&2; exit 1; }
exit 0
EOS
  cat > "$SB/bin/kubectl" <<'EOS'
#!/bin/bash
echo "kubectl $*" >> "${STUB_LOG}.k8s"
case "$*" in
  *"jsonpath={.spec.syncPolicy.automated.selfHeal}|"*) printf '%s|%s|%s' "${STUB_SELFHEAL:-}" "${STUB_SYNC:-Synced}" "${STUB_HEALTH:-Healthy}" ;;
  *"get secret kps-grafana"*"admin-password"*) [ -n "${STUB_NO_SECRET:-}" ] && { echo 'NotFound' >&2; exit 1; }; printf 'Z3JhZnB3' ;;
  *"get secret kps-grafana"*"admin-user"*) printf 'YWRtaW4=' ;;
  *" scale "*) echo "deployment.apps/opslab-app scaled" ;;
  *" set image "*) echo "deployment.apps/opslab-app image updated" ;;
  *" set env "*) echo "deployment.apps/opslab-app env updated" ;;
  *"patch service/"*) echo "service/opslab-app patched" ;;
  *"get secret argocd-initial-admin-secret"*) [ -n "${STUB_NO_SECRET:-}" ] && { echo 'Error from server (NotFound)' >&2; exit 1; }; printf 'c3R1YnB3' ;;
  *"get crd probes.monitoring.coreos.com"*) [ -n "${STUB_NO_CRD:-}" ] && { echo 'NotFound' >&2; exit 1; }; echo probes.monitoring.coreos.com ;;
esac
[ -n "${STUB_KUBECTL_FAIL:-}" ] && case "$*" in *"$STUB_KUBECTL_FAIL"*) echo "kubectl: failed" >&2; exit 1 ;; esac
exit 0
EOS
  cat > "$SB/bin/helm" <<'EOS'
#!/bin/bash
echo "helm $*" >> "${STUB_LOG}.k8s"
exit 0
EOS
  cat > "$SB/bin/git" <<'EOS'
#!/bin/bash
echo "git $*" >> "${STUB_LOG}.k8s"
if [ -n "${STUB_GIT_NOTHING:-}" ]; then
  case "$*" in *" commit "*) echo "nothing to commit" >&2; exit 1 ;; *" diff "*) exit 0 ;; esac
else
  case "$*" in *" diff "*) exit 1 ;; esac
fi
exit 0
EOS
  chmod +x "$SB"/bin/*
}
g10() { out=$(/bin/bash "$G10" "$@" 2>&1) && rc=0 || rc=$?; }
k8slog() { cat "$STUB_LOG.k8s"; }

test_usage_without_arguments_exits_2() { d10_setup; g10; assert_status "$rc" 2 "$out"; assert_contains "$out" "Usage"; }
test_unknown_subcommand_exits_2() { d10_setup; g10 bogus; assert_status "$rc" 2 "$out"; }
test_check_fails_when_docker_is_down() { d10_setup; export STUB_DOCKER=down; g10 check; assert_nonzero "$rc"; assert_contains "$out" "Docker is not running"; assert_not_contains "$(k8slog)" "kind create"; }
test_check_fails_when_a_tool_is_missing() { d10_setup; rm "$SB/bin/helm"; g10 check; assert_nonzero "$rc"; assert_contains "$out" "helm: not found"; }
test_check_passes_with_everything_present() { d10_setup; g10 check; assert_status "$rc" 0 "$out"; assert_contains "$out" "OK"; }
test_refuses_a_cluster_name_that_is_not_opslab() {
  d10_setup; export KIND_CLUSTER=prod
  local s; for s in cluster argocd monitoring password down sync status; do g10 $s; assert_nonzero "$rc" "($s)"; assert_contains "$out" "must start with opslab-"; done
  [ ! -s "$STUB_LOG.k8s" ] || fail "a tool was called: $(k8slog)"
}
test_cluster_creates_from_pinned_config_then_loads_image() {
  d10_setup; unset STUB_KIND_CLUSTERS; g10 cluster; assert_status "$rc" 0 "$out"
  assert_contains "$(k8slog)" "kind create cluster --name opslab-gitops --config"
  assert_contains "$(k8slog)" "kind load docker-image opslab-app:day10 --name opslab-gitops"
  local c l; c=$(/usr/bin/grep -n 'kind create' "$STUB_LOG.k8s" | sed -n 1p | cut -d: -f1); l=$(/usr/bin/grep -n 'kind load' "$STUB_LOG.k8s" | sed -n 1p | cut -d: -f1)
  [ "$c" -lt "$l" ] || fail "load before create"
  assert_contains "$(cat "$STUB_LOG.docker")" "build"; assert_contains "$(cat "$STUB_LOG.docker")" "TARGETARCH=arm64"
  assert_contains "$(cat "$STUB_LOG.docker")" "opslab-app:day10"
}
test_cluster_existing_is_not_recreated() { d10_setup; export STUB_KIND_CLUSTERS=opslab-gitops; g10 cluster; assert_status "$rc" 0 "$out"; assert_not_contains "$(k8slog)" "kind create"; assert_contains "$(k8slog)" "kind load docker-image"; }
test_cluster_create_failure_stops_before_load() { d10_setup; unset STUB_KIND_CLUSTERS; export STUB_KIND_FAIL=create; g10 cluster; assert_nonzero "$rc"; assert_not_contains "$(k8slog)" "kind load"; }
test_cluster_amd64_host_builds_amd64() {
  d10_setup; unset STUB_KIND_CLUSTERS; printf '#!/bin/bash\n[ "${1:-}" = -m ] && { echo x86_64; exit 0; }\nexec /usr/bin/uname "$@"\n' > "$SB/bin/uname"
  g10 cluster; assert_status "$rc" 0 "$out"; assert_contains "$(cat "$STUB_LOG.docker")" "TARGETARCH=amd64"
}
test_argocd_installs_pinned_version_server_side() {
  d10_setup; g10 argocd; assert_status "$rc" 0 "$out"
  assert_contains "$(k8slog)" "argo-cd/v3.6.3/manifests/install.yaml"; assert_contains "$(k8slog)" "--server-side"
  assert_not_contains "$(k8slog)" "stable/manifests"; assert_not_contains "$(k8slog)" "latest"
  assert_contains "$(k8slog)" "wait --for=condition=available"
}
test_every_kubectl_and_helm_call_names_the_kind_context() {
  d10_setup; g10 argocd; g10 monitoring; g10 status; /usr/bin/grep -q "^kubectl " "$STUB_LOG.k8s" || fail "no kubectl call logged"
  local bad; bad=$(/usr/bin/grep -E '^(kubectl|helm) ' "$STUB_LOG.k8s" | /usr/bin/grep -v -E -e '--context kind-opslab-gitops|--kube-context kind-opslab-gitops' || true)
  [ -z "$bad" ] || fail "call without the context: $bad"
}
test_monitoring_pins_chart_versions_and_values() {
  d10_setup; g10 monitoring; assert_status "$rc" 0 "$out"
  assert_contains "$(k8slog)" "kube-prometheus-stack --version 94.2.2"; assert_contains "$(k8slog)" "prometheus-blackbox-exporter --version 12.0.0"
  assert_contains "$(k8slog)" "monitoring-values.yaml"; assert_contains "$(k8slog)" "--wait"
}
test_monitoring_failure_is_not_swallowed() { d10_setup; export STUB_KUBECTL_FAIL="wait"; g10 monitoring; assert_nonzero "$rc"; }
test_password_comes_from_the_cluster() {
  d10_setup; g10 password; assert_status "$rc" 0 "$out"; assert_contains "$out" "stubpw"
  assert_contains "$(k8slog)" "get secret argocd-initial-admin-secret"
  ! /usr/bin/grep -q 'stubpw' "$G10" || fail "password literal in script"
}
test_password_missing_secret_fails_closed() { d10_setup; export STUB_NO_SECRET=1; g10 password; assert_nonzero "$rc"; assert_contains "$out" "initial admin secret"; }
test_app_rejects_a_bad_repo_url() {
  d10_setup; local u; for u in "" "http://github.com/a/b" 'https://github.com/a/b;rm' "git@github.com:a/b.git" 'https://github.com/a b'; do g10 app "$u"; assert_nonzero "$rc" "($u)"; done
  assert_not_contains "$(k8slog)" "apply"
}
test_app_requires_the_monitoring_crds() { d10_setup; export STUB_NO_CRD=1; g10 app https://github.com/someone/opslab-gitops; assert_nonzero "$rc"; assert_contains "$out" "monitoring"; assert_not_contains "$(k8slog)" "apply"; }
test_app_applies_manual_sync_application_for_the_repo() {
  d10_setup; g10 app https://github.com/someone/opslab-gitops; assert_status "$rc" 0 "$out"
  assert_contains "$(k8slog)" "apply -f"; local f=$DAY10_OUT/application.yaml
  [ -f "$f" ] || fail "no application.yaml"
  /usr/bin/grep -q 'repoURL: https://github.com/someone/opslab-gitops' "$f" || fail "repoURL"
  /usr/bin/grep -q 'path: opslab' "$f" || fail "path"
  ! /usr/bin/grep -q 'automated' "$f" || fail "starts with automated sync"
}
test_repo_copies_manifests_and_commits_locally_never_pushes() {
  d10_setup; g10 repo; assert_status "$rc" 0 "$out"
  [ -f "$DAY10_OUT/gitops-repo/opslab/deployment.yaml" ] || fail "no deployment.yaml"
  assert_contains "$(k8slog)" "git -C $DAY10_OUT/gitops-repo init"; assert_contains "$(k8slog)" "commit"
  assert_not_contains "$(k8slog)" "push"; assert_not_contains "$(k8slog)" "remote"
  assert_contains "$out" "git remote add origin"
}
test_repo_rerun_with_nothing_changed_is_safe() {
  d10_setup; export STUB_GIT_NOTHING=1; g10 repo; assert_status "$rc" 0 "$out"
  assert_not_contains "$(k8slog)" " commit "; assert_contains "$out" "nothing changed"
}
test_shipped_manifests_pin_tags_and_hold_no_secret() {
  local d=$LABS_DIR/day10 f
  ! /usr/bin/grep -rn -E 'image:.*(:latest|[a-z]$)' "$d/gitops" || fail "image without a pinned tag"
  ! /usr/bin/grep -rn -i -E 'password|secret|token' "$d/gitops" "$d/monitoring-values.yaml" "$d/blackbox-values.yaml" || fail "secret-like word"
  /usr/bin/grep -q 'image: opslab-app:day10' "$d/gitops/opslab/deployment.yaml" || fail "app image tag"
  /usr/bin/grep -q 'kindest/node:v[0-9.]*@sha256:' "$d/kind-config.yaml" || fail "kind node image not pinned by tag and digest"
  for f in deployment service probe alert-rule dashboard; do [ -s "$d/gitops/opslab/$f.yaml" ] || fail "missing $f.yaml"; done
}
test_alert_and_dashboard_use_the_probe_and_the_label() {
  local d=$LABS_DIR/day10/gitops/opslab
  /usr/bin/grep -q 'alert: OpslabAppNotReady' "$d/alert-rule.yaml" || fail "alert"; /usr/bin/grep -q 'probe_success' "$d/alert-rule.yaml" || fail "expr"
  /usr/bin/grep -q 'grafana_dashboard: "1"' "$d/dashboard.yaml" || fail "dashboard label"
  sed -n '/opslab-app.json: |/,$p' "$d/dashboard.yaml" | sed '1d' | sed 's/^    //' | jq -e '.panels | length >= 3' >/dev/null || fail "dashboard JSON invalid or has fewer than 3 panels"
}
test_drill_inject_hides_the_fault_and_refuses_twice() {
  d10_setup; export DRILL_PICK=1; g10 drill inject; assert_status "$rc" 0 "$out"
  assert_not_contains "$out" "image"; assert_not_contains "$out" "replicas"; assert_not_contains "$out" "selector"
  [ -s "$DAY10_OUT/drill.state" ] || fail "no state"; assert_contains "$(k8slog)" "--namespace opslab"
  g10 drill inject; assert_nonzero "$rc"; assert_contains "$out" "already active"
}
test_drill_reveal_restore_and_no_state() {
  d10_setup; g10 drill reveal; assert_nonzero "$rc"; assert_contains "$out" "no drill"
  g10 drill restore; assert_nonzero "$rc"; assert_contains "$out" "no drill"
  export DRILL_PICK=0; g10 drill inject; g10 drill reveal; assert_status "$rc" 0 "$out"; assert_contains "$out" "replicas"
  g10 drill restore; assert_status "$rc" 0 "$out"; [ ! -e "$DAY10_OUT/drill.state" ] || fail "state kept"
  assert_contains "$(k8slog)" "operation"
}
test_drill_picks_cover_four_distinct_faults() {
  d10_setup; local i seen=
  for i in 0 1 2 3; do rm -f "$DAY10_OUT/drill.state"; export DRILL_PICK=$i; g10 drill inject; assert_status "$rc" 0 "$out"; g10 drill reveal; seen="$seen|$out"; done
  [ "$(printf '%s' "$seen" | tr '|' '\n' | sort -u | grep -c .)" -eq 4 ] || fail "faults not distinct: $seen"
}
test_down_removes_cluster_image_and_output_only() {
  d10_setup; mkdir -p "$DAY10_OUT"; touch "$DAY10_OUT/x"
  g10 down; assert_status "$rc" 0 "$out"
  assert_contains "$(k8slog)" "kind delete cluster --name opslab-gitops"; assert_contains "$(cat "$STUB_LOG.docker")" "rmi opslab-app:day10"
  [ ! -e "$DAY10_OUT" ] || fail "output dir kept"; assert_not_contains "$(cat "$STUB_LOG.docker")" "prune"
}
test_down_without_a_cluster_is_safe_and_repeatable() { d10_setup; unset STUB_KIND_CLUSTERS; g10 down; assert_status "$rc" 0 "$out"; assert_not_contains "$(k8slog)" "kind delete"; g10 down; assert_status "$rc" 0 "$out"; }
test_down_refuses_while_docker_is_down() { d10_setup; export STUB_DOCKER=down; g10 down; assert_nonzero "$rc"; assert_contains "$out" "Docker is not running"; }
test_messages_hold_no_command_substitution() {
  ! /usr/bin/grep -n -E '(echo|die|ok|printf|warn)[^|;]*"[^"]*\$\(' "$G10" || fail "command substitution inside a message"
}
test_script_is_bash32_safe() {
  /bin/bash -n "$G10" || fail "syntax"
  ! /usr/bin/grep -n -E 'declare -A|mapfile|readarray|\$\{[a-zA-Z_]+,,\}|\|&' "$G10" || fail "bash 4 feature"
  ! /usr/bin/grep -n -E '(^|[^a-z-])kubectl +(get|apply|create|patch|scale|set|wait|port-forward|delete)' "$G10" || fail "kubectl without the k() wrapper"
}

# ---- fix round 1: exact arguments, failure paths, guards ----
test_sync_and_restore_patch_carry_create_namespace_and_the_operation() {
  d10_setup; g10 sync; assert_status "$rc" 0 "$out"
  assert_contains "$(k8slog)" 'patch application opslab-app -n argocd --type merge -p'
  assert_contains "$(k8slog)" '"operation":{'; assert_contains "$(k8slog)" '"sync":{'
  assert_contains "$(k8slog)" '"syncOptions":["CreateNamespace=true"]'
  : > "$STUB_LOG.k8s"; export DRILL_PICK=0; g10 drill inject; assert_status "$rc" 0 "$out"; : > "$STUB_LOG.k8s"
  g10 drill restore; assert_status "$rc" 0 "$out"
  assert_contains "$(k8slog)" '"syncOptions":["CreateNamespace=true"]'; assert_contains "$(k8slog)" '"force":true'
}
test_sync_failure_is_not_swallowed() { d10_setup; export STUB_KUBECTL_FAIL="patch application"; g10 sync; assert_nonzero "$rc"; assert_not_contains "$out" "OK:"; }
test_restore_failure_is_not_swallowed_and_keeps_the_record() {
  d10_setup; export DRILL_PICK=0; g10 drill inject; assert_status "$rc" 0 "$out"
  export STUB_KUBECTL_FAIL="patch application"; g10 drill restore; assert_nonzero "$rc"; [ -s "$DAY10_OUT/drill.state" ] || fail "record removed although the repair failed"
}
test_drills_run_the_exact_kubectl_changes() {
  d10_setup; local i; local want0='scale deployment/opslab-app --replicas=0 --namespace opslab' want1='set image deployment/opslab-app app=opslab-app:missing --namespace opslab'
  local want2='patch service/opslab-app --namespace opslab --type merge -p {"spec":{"selector":{"app.kubernetes.io/name":"opslab-app-typo"}}}' want3='set env deployment/opslab-app READY=false --namespace opslab'
  for i in 0 1 2 3; do
    rm -f "$DAY10_OUT/drill.state"; : > "$STUB_LOG.k8s"; export DRILL_PICK=$i; g10 drill inject; assert_status "$rc" 0 "$out"
    eval "assert_contains \"\$(k8slog)\" \"\$want$i\""
  done
}
test_drill_inject_prints_none_of_the_kubectl_messages() {
  d10_setup; local i; for i in 0 1 2 3; do rm -f "$DAY10_OUT/drill.state"; export DRILL_PICK=$i; g10 drill inject; assert_status "$rc" 0 "$out"
    assert_not_contains "$out" "scaled"; assert_not_contains "$out" "updated"; assert_not_contains "$out" "patched"; done
}
test_drill_inject_failure_leaves_no_record() {
  d10_setup; export DRILL_PICK=1 STUB_KUBECTL_FAIL="set image"; g10 drill inject; assert_nonzero "$rc"; [ ! -e "$DAY10_OUT/drill.state" ] || fail "record kept after a failed change"
}
test_drill_inject_refuses_while_self_heal_is_on() {
  d10_setup; export STUB_SELFHEAL=true DRILL_PICK=0; g10 drill inject; assert_nonzero "$rc"; assert_contains "$out" "self-heal"
  assert_not_contains "$(k8slog)" "scale"; [ ! -e "$DAY10_OUT/drill.state" ] || fail "record written"
}
test_drill_inject_refuses_when_the_application_is_not_synced_and_healthy() {
  d10_setup; export DRILL_PICK=0 STUB_SYNC=OutOfSync; g10 drill inject; assert_nonzero "$rc"; assert_contains "$out" "Synced"; assert_not_contains "$(k8slog)" "scale"
  export STUB_SYNC=Synced STUB_HEALTH=Progressing; g10 drill inject; assert_nonzero "$rc"; assert_not_contains "$(k8slog)" "scale"
}
test_app_yaml_keeps_create_namespace_for_automated_syncs() {
  d10_setup; g10 app https://github.com/someone/opslab-gitops; assert_status "$rc" 0 "$out"; /usr/bin/grep -q 'CreateNamespace=true' "$DAY10_OUT/application.yaml" || fail "CreateNamespace missing"
}
test_down_failure_to_delete_the_cluster_is_not_reported_as_ok() { d10_setup; export STUB_KIND_FAIL=delete; g10 down; assert_nonzero "$rc"; assert_not_contains "$out" "OK:"; }
test_cluster_name_characters_are_checked() {
  d10_setup; local n; for n in opslab-Bad opslab-a_b "opslab-a.b" "opslab-a b"; do export KIND_CLUSTER=$n; g10 status; assert_nonzero "$rc" "($n)"; done
  [ ! -s "$STUB_LOG.k8s" ] || fail "a tool was called: $(k8slog)"
}
test_forward_targets_the_right_service_and_ports() {
  d10_setup; g10 forward argocd; assert_contains "$(k8slog)" "port-forward svc/argocd-server -n argocd 8080:443"
  g10 forward grafana; assert_contains "$(k8slog)" "port-forward svc/kps-grafana -n monitoring 3000:80"
  g10 forward prometheus; assert_contains "$(k8slog)" "port-forward svc/kps-prometheus -n monitoring 9090:9090"
  g10 forward nonsense; assert_nonzero "$rc"
}
test_monitoring_installs_blackbox_with_its_values() {
  d10_setup; g10 monitoring; assert_status "$rc" 0 "$out"
  /usr/bin/grep -E 'upgrade --install blackbox' "$STUB_LOG.k8s" | /usr/bin/grep -q 'blackbox-values.yaml' || fail "blackbox values not passed"
  /usr/bin/grep -E 'upgrade --install kps' "$STUB_LOG.k8s" | /usr/bin/grep -q 'monitoring-values.yaml' || fail "kps values not passed"
}
test_repo_sets_a_local_identity_and_signing_off() {
  d10_setup; g10 repo; assert_status "$rc" 0 "$out"
  assert_contains "$(k8slog)" "config user.name opslab"; assert_contains "$(k8slog)" "config user.email opslab@example.invalid"; assert_contains "$(k8slog)" "config commit.gpgsign false"
}
test_repo_refuses_when_the_copy_has_an_extra_file() {
  d10_setup; g10 repo; assert_status "$rc" 0 "$out"; rm -rf "$DAY10_OUT/gitops-repo/opslab"; mkdir -p "$DAY10_OUT/gitops-repo/opslab"; cp "$LABS_DIR/day10/gitops/opslab/"*.yaml "$DAY10_OUT/gitops-repo/opslab/"; touch "$DAY10_OUT/gitops-repo/opslab/stale.yaml"
  g10 repo; assert_nonzero "$rc"; assert_contains "$out" "differs"; [ -e "$DAY10_OUT/gitops-repo/opslab/stale.yaml" ] || fail "the learner's file was deleted"
}
test_repo_refuses_to_overwrite_the_learners_edits() {
  d10_setup; g10 repo; assert_status "$rc" 0 "$out"; echo "replicas: 3" >> "$DAY10_OUT/gitops-repo/opslab/deployment.yaml"
  g10 repo; assert_nonzero "$rc"; assert_contains "$out" "differs"; /usr/bin/grep -q 'replicas: 3' "$DAY10_OUT/gitops-repo/opslab/deployment.yaml" || fail "edit lost"
}
test_repo_rerun_unchanged_copy_is_accepted() { d10_setup; g10 repo; assert_status "$rc" 0 "$out"; g10 repo; assert_status "$rc" 0 "$out"; [ ! -e "$DAY10_OUT/gitops-repo/opslab/opslab" ] || fail "nested copy"; [ -f "$DAY10_OUT/gitops-repo/opslab/deployment.yaml" ] || fail "copy missing"; }
test_password_grafana_reads_its_own_secret() {
  d10_setup; g10 password grafana; assert_status "$rc" 0 "$out"; assert_contains "$out" "grafpw"; assert_contains "$out" "admin"
  assert_contains "$(k8slog)" "get secret kps-grafana -n monitoring"; ! /usr/bin/grep -q 'grafpw' "$G10" || fail "literal"
  export STUB_NO_SECRET=1; g10 password grafana; assert_nonzero "$rc"
  g10 password bogus; assert_nonzero "$rc"
}
test_down_refuses_an_output_folder_that_is_not_out_day10() {
  d10_setup; local keep="$SB/keep"; mkdir -p "$keep"; touch "$keep/precious"
  export DAY10_OUT="$keep"; g10 down; assert_nonzero "$rc"; assert_contains "$out" "out/day10"; [ -e "$keep/precious" ] || fail "foreign folder deleted"
  export DAY10_OUT="$SB/a/../keep/out/day10"; g10 down; assert_nonzero "$rc"
  assert_not_contains "$(k8slog)" "kind delete"
}

# ---- fix round 2 ----
test_self_heal_refusal_points_to_step_7_where_the_command_is() {
  d10_setup; export STUB_SELFHEAL=true DRILL_PICK=0; g10 drill inject; assert_nonzero "$rc"; assert_contains "$out" "end of step 7"; assert_not_contains "$out" "step 9"
}
test_inject_message_says_reveal_before_restore() {
  d10_setup; export DRILL_PICK=0; g10 drill inject; assert_status "$rc" 0 "$out"
  local hint; hint=$(printf '%s\n' "$out" | /usr/bin/grep '^Then:' | sed -n 1p)
  case "$hint" in *reveal*restore*) ;; *) fail "reveal must come before restore: $hint" ;; esac
}
test_readme_and_day_file_step_8_use_an_explicit_sync_and_not_automated() {
  local r=$LABS_DIR/day10/README.md c=$LABS_DIR/../content/day10.md
  ! /usr/bin/grep -q 'automated now' "$r" || fail "automated now is still in the README"
  sed -n '/^## Step 8/,/^## Step 9/p' "$r" | /usr/bin/grep -q 'gitops.sh sync' || fail "README step 8 has no explicit sync"
  sed -n '/^### Step 8/,/^### Step 9/p' "$c" | /usr/bin/grep -q 'gitops.sh sync' || fail "day file step 8 has no explicit sync"
  sed -n '/^## Step 8/,/^## Step 9/p' "$r" | /usr/bin/grep -q 'Synced' || fail "README step 8 does not end on Synced and Healthy"
  local sec res
  for sec in "README:$(sed -n '/^## Step 8/,/^## Step 9/p' "$r")" "DAYFILE:$(sed -n '/^### Step 8/,/^### Step 9/p' "$c")"; do
    res=$(printf '%s\n' "${sec#*:}" | awk '{ line=$0; while (match(line, /OutOfSync|gitops\.sh sync/)) { t=substr(line, RSTART, RLENGTH); line=substr(line, RSTART+RLENGTH)
        if (t=="OutOfSync") seen=1; else { if (!seen) bad++; n++; seen=0 } } } END { print n+0 "|" bad+0 }')
    [ "$res" = "2|0" ] || fail "${sec%%:*}: expected two syncs, each after an OutOfSync, got $res"
  done
}
