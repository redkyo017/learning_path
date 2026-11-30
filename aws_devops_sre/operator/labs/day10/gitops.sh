#!/usr/bin/env bash
# Day 10 helper: a throwaway local kind cluster with Argo CD, Prometheus, Grafana and the opslab app. No AWS, no account.
#
#   gitops.sh check                  tools and Docker present? (read only)
#   gitops.sh cluster                build the app image, create the kind cluster (pinned node image), load the image
#   gitops.sh argocd                 install Argo CD (pinned version, server-side apply) and wait until it is available
#   gitops.sh monitoring             install kube-prometheus-stack and the blackbox exporter (pinned charts) and wait
#   gitops.sh repo                   copy gitops/ to labs/out/day10/gitops-repo and make a LOCAL git commit (never pushes)
#   gitops.sh app REPO_URL           create the Argo CD Application for your public repo (manual sync first)
#   gitops.sh sync                   ask Argo CD to sync now (same as the Sync button)
#   gitops.sh status                 Application, pods and alert rule state (read only)
#   gitops.sh password [argocd|grafana]   print the Argo CD (default) or Grafana admin login read from the cluster now (read only)
#   gitops.sh forward argocd|grafana|prometheus   foreground port-forward; Ctrl-C ends it
#   gitops.sh drill inject|reveal|restore         one unseen change made directly in the cluster (drift) for the blind step
#   gitops.sh down                   delete the cluster, the app image and labs/out/day10
#
# Safety: every call names the context kind-$KIND_CLUSTER. The cluster name must start with opslab-, so a company or Docker Desktop
# context is never touched. Versions are read at the release pages on 2026-11-29 (see the day file).
# Not run against a live cluster by its author; the tests use stubs.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LABS=$(cd "$HERE/.." && pwd)
OUT=${DAY10_OUT:-$LABS/out/day10}
APP_DIR=${DAY10_APP_DIR:-$HERE/../../app}
CLUSTER=${KIND_CLUSTER:-opslab-gitops}
CTX=kind-$CLUSTER
IMAGE=opslab-app:day10
ARGO_VERSION=v3.6.3
KPS_VERSION=94.2.2
BBOX_VERSION=12.0.0

die() { echo "ERROR: $*" >&2; exit 1; }
ok() { echo "OK: $*"; }
usage() { sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

case "${1:-}" in
  '') echo "Usage:" >&2; usage >&2; exit 2 ;;
  -h|--help) echo "Usage:"; usage; exit 0 ;;
  check|cluster|argocd|monitoring|repo|app|sync|status|password|forward|drill|down) ;;
  *) echo "Usage:" >&2; usage >&2; exit 2 ;;
esac
cmd=$1; shift

case "$CLUSTER" in
  opslab-?*) ;;
  *) die "KIND_CLUSTER '$CLUSTER' must start with opslab-: this helper never touches another cluster" ;;
esac
case "$CLUSTER" in
  *[!a-z0-9-]*) die "KIND_CLUSTER may hold only a-z, 0-9 and -" ;;
esac

case "$OUT" in
  *..*) die "DAY10_OUT must not contain '..': down deletes it" ;;
  */out/day10) ;;
  *) die "DAY10_OUT must end in /out/day10 ($OUT): down deletes that folder, so any other path is refused" ;;
esac

k() { kubectl --context "$CTX" "$@"; }
h() { helm --kube-context "$CTX" "$@"; }

need_docker() {
  docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop, wait for the whale to settle, and rerun."
}
need_tools() {
  local t miss=0
  for t in docker kind kubectl helm git; do
    if ! command -v "$t" >/dev/null 2>&1; then echo "ERROR: $t: not found (brew install $t; docker comes with Docker Desktop)" >&2; miss=1; fi
  done
  [ "$miss" -eq 0 ] || exit 1
}
cluster_exists() {
  local list
  list=$(kind get clusters 2>/dev/null) || die "kind could not list clusters"
  printf '%s\n' "$list" | /usr/bin/grep -qx "$CLUSTER"
}
need_cluster() { cluster_exists || die "cluster $CLUSTER does not exist: run ./day10/gitops.sh cluster"; }

case "$cmd" in
  check)
    need_docker; need_tools
    ok "docker answers; kind, kubectl, helm and git are on the PATH. Versions to record: kind version, helm version --short."
    ;;

  cluster)
    need_docker; need_tools
    [ -f "$APP_DIR/Dockerfile" ] || die "no Dockerfile in $APP_DIR"
    arch=$(uname -m) || die "uname failed"
    case "$arch" in
      arm64|aarch64) tarch=arm64 ;;
      x86_64) tarch=amd64 ;;
      *) die "unknown CPU $arch" ;;
    esac
    docker build --build-arg "TARGETARCH=$tarch" -t "$IMAGE" "$APP_DIR" || die "docker build failed"
    if cluster_exists; then
      echo "cluster $CLUSTER exists: not recreating it"
    else
      kind create cluster --name "$CLUSTER" --config "$HERE/kind-config.yaml" || die "kind create failed"
    fi
    kind load docker-image "$IMAGE" --name "$CLUSTER" || die "kind load failed"
    ok "cluster $CLUSTER ready, image $IMAGE loaded (context $CTX)"
    ;;

  argocd)
    need_cluster
    k get namespace argocd >/dev/null 2>&1 || k create namespace argocd || die "namespace argocd failed"
    k apply -n argocd --server-side --force-conflicts -f "https://raw.githubusercontent.com/argoproj/argo-cd/$ARGO_VERSION/manifests/install.yaml" || die "Argo CD install failed"
    k wait --for=condition=available deployment --all -n argocd --timeout=300s || die "Argo CD did not become available in 300 s: k get pods -n argocd"
    ok "Argo CD $ARGO_VERSION is available. Password: ./day10/gitops.sh password; UI: ./day10/gitops.sh forward argocd"
    ;;

  monitoring)
    need_cluster
    h repo add prometheus-community https://prometheus-community.github.io/helm-charts || die "helm repo add failed"
    h repo update prometheus-community || die "helm repo update failed"
    h upgrade --install kps prometheus-community/kube-prometheus-stack --version "$KPS_VERSION" --namespace monitoring --create-namespace -f "$HERE/monitoring-values.yaml" --wait --timeout 10m || die "kube-prometheus-stack install failed"
    h upgrade --install blackbox prometheus-community/prometheus-blackbox-exporter --version "$BBOX_VERSION" --namespace monitoring -f "$HERE/blackbox-values.yaml" --wait --timeout 5m || die "blackbox exporter install failed"
    k wait --for=condition=available deployment --all -n monitoring --timeout=300s || die "monitoring deployments not available in 300 s"
    ok "kube-prometheus-stack $KPS_VERSION and blackbox exporter $BBOX_VERSION installed in namespace monitoring"
    ;;

  repo)
    [ -d "$HERE/gitops/opslab" ] || die "missing $HERE/gitops/opslab"
    R=$OUT/gitops-repo
    if [ -d "$R/opslab" ] && ! diff -r "$HERE/gitops/opslab" "$R/opslab" >/dev/null 2>&1; then
      die "$R/opslab differs from the shipped manifests (your edits or commits): not overwriting it. To start over, delete $R yourself and rerun."
    fi
    mkdir -p "$R" || die "cannot create $R"
    rm -rf "$R/opslab" || die "cannot clear $R/opslab"
    cp -R "$HERE/gitops/opslab" "$R/opslab" || die "copy failed"
    git -C "$R" init -b main || die "git init failed"
    git -C "$R" config user.name opslab || die "git config failed"
    git -C "$R" config user.email opslab@example.invalid || die "git config failed"
    git -C "$R" config commit.gpgsign false || die "git config failed"
    git -C "$R" add opslab || die "git add failed"
    if git -C "$R" diff --cached --quiet; then
      echo "nothing changed since the last commit: not committing again"
    else
      git -C "$R" commit -m "opslab app manifests" || die "git commit failed"
    fi
    ok "local repository $R is committed. Nothing was pushed. Commits you make there use the name opslab, not your own."
    echo "Next: make an EMPTY PUBLIC repository on your GitHub account (no README), then run, inside $R:"
    echo "  git remote add origin https://github.com/YOU/opslab-gitops.git"
    echo "  git push -u origin main"
    echo "Then: ./day10/gitops.sh app https://github.com/YOU/opslab-gitops"
    ;;

  app)
    need_cluster
    url=${1:-}
    case "$url" in
      https://github.com/*) ;;
      *) die "REPO_URL must start with https://github.com/ (a public repository: no credentials are used)" ;;
    esac
    case "$url" in
      *[!A-Za-z0-9:./_-]*) die "REPO_URL may hold only letters, digits and : . / _ -" ;;
    esac
    k get crd probes.monitoring.coreos.com >/dev/null 2>&1 || die "the monitoring CRDs are missing: run ./day10/gitops.sh monitoring first (Argo CD would fail to sync the Probe and PrometheusRule)"
    mkdir -p "$OUT" || die "cannot create $OUT"
    cat > "$OUT/application.yaml" <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: opslab-app
  namespace: argocd
spec:
  project: default
  source:
    repoURL: $url
    targetRevision: main
    path: opslab
  destination:
    server: https://kubernetes.default.svc
    namespace: opslab
  syncPolicy:
    syncOptions:
      - CreateNamespace=true
EOF
    k apply -f "$OUT/application.yaml" || die "apply failed"
    ok "Application opslab-app created with MANUAL sync. Look at it, then: ./day10/gitops.sh sync"
    ;;

  sync)
    need_cluster
    k patch application opslab-app -n argocd --type merge -p '{"operation":{"initiatedBy":{"username":"opslab"},"sync":{"syncStrategy":{"apply":{}},"syncOptions":["CreateNamespace=true"]}}}' || die "could not start a sync (is the Application there? ./day10/gitops.sh status)"
    ok "sync requested; watch: ./day10/gitops.sh status"
    ;;

  status)
    need_cluster
    k get application -n argocd -o custom-columns=NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REVISION:.status.sync.revision || die "cannot read applications"
    k get deployment,pods -n opslab || echo "namespace opslab not there yet"
    k get prometheusrule -n opslab || echo "no PrometheusRule yet"
    ;;

  password)
    need_cluster
    which=${1:-argocd}
    case "$which" in
      argocd)
        enc=$(k get secret argocd-initial-admin-secret -n argocd -o jsonpath='{.data.password}') || die "cannot read the initial admin secret: Argo CD is not installed, or the secret was deleted after you changed the password"
        [ -n "$enc" ] || die "the initial admin secret has no password field"
        pw=$(printf '%s' "$enc" | base64 -d) || die "could not decode the secret"
        echo "user: admin"
        echo "password: $pw"
        ;;
      grafana)
        uenc=$(k get secret kps-grafana -n monitoring -o jsonpath='{.data.admin-user}') || die "cannot read the Grafana secret kps-grafana: run ./day10/gitops.sh monitoring first"
        penc=$(k get secret kps-grafana -n monitoring -o jsonpath='{.data.admin-password}') || die "cannot read the Grafana secret kps-grafana"
        [ -n "$uenc" ] && [ -n "$penc" ] || die "the Grafana secret has no admin-user or admin-password field"
        gu=$(printf '%s' "$uenc" | base64 -d) || die "could not decode the user"
        gp=$(printf '%s' "$penc" | base64 -d) || die "could not decode the password"
        echo "user: $gu"
        echo "password: $gp"
        ;;
      *) die "password argocd|grafana" ;;
    esac
    ;;

  forward)
    need_cluster
    case "${1:-}" in
      argocd) echo "Argo CD: https://localhost:8080 (accept the self-signed certificate; user admin)"; k port-forward svc/argocd-server -n argocd 8080:443 ;;
      grafana) echo "Grafana: http://localhost:3000"; k port-forward svc/kps-grafana -n monitoring 3000:80 ;;
      prometheus) echo "Prometheus: http://localhost:9090 (Alerts and Targets pages)"; k port-forward svc/kps-prometheus -n monitoring 9090:9090 ;;
      *) die "forward argocd|grafana|prometheus" ;;
    esac
    ;;

  drill)
    need_cluster
    S=$OUT/drill.state
    sub=${1:-}
    case "$sub" in
      inject)
        [ ! -e "$S" ] || die "a drill is already active: restore it first"
        state=$(k get application opslab-app -n argocd -o 'jsonpath={.spec.syncPolicy.automated.selfHeal}|{.status.sync.status}|{.status.health.status}') || die "cannot read the Application opslab-app: run steps 1 to 4 first"
        heal=${state%%|*}; rest=${state#*|}; syncst=${rest%%|*}; healthst=${rest#*|}
        [ "$heal" != true ] || die "self-heal is on: Argo CD would undo the change in seconds. Turn automated sync off first (the command at the end of step 7 of the lab README)."
        [ "$syncst" = Synced ] && [ "$healthst" = Healthy ] || die "the Application must be Synced and Healthy before a drill (now: sync=$syncst health=$healthst): ./day10/gitops.sh status"
        mkdir -p "$OUT" || die "cannot create $OUT"
        n=${DRILL_PICK:-$((RANDOM % 4))}
        case "$n" in
          0) name="replicas scaled to 0" ;;
          1) name="image tag changed to one that does not exist" ;;
          2) name="service selector changed" ;;
          3) name="READY set to false (readyz returns 503)" ;;
          *) die "DRILL_PICK must be 0 to 3" ;;
        esac
        printf '%s\n' "$name" > "$S" || die "cannot record the drill"
        case "$n" in
          0) k scale deployment/opslab-app --replicas=0 --namespace opslab >/dev/null || { rm -f "$S"; die "inject failed"; } ;;
          1) k set image deployment/opslab-app app=opslab-app:missing --namespace opslab >/dev/null || { rm -f "$S"; die "inject failed"; } ;;
          2) k patch service/opslab-app --namespace opslab --type merge -p '{"spec":{"selector":{"app.kubernetes.io/name":"opslab-app-typo"}}}' >/dev/null || { rm -f "$S"; die "inject failed"; } ;;
          3) k set env deployment/opslab-app READY=false --namespace opslab >/dev/null || { rm -f "$S"; die "inject failed"; } ;;
        esac
        echo "A change was made directly in the cluster (not in git). Find it from what Argo CD, kubectl and the dashboard show."
        echo "Then: ./day10/gitops.sh drill reveal to check your answer, and drill restore to repair it."
        ;;
      reveal)
        [ -s "$S" ] || die "no drill recorded"
        what=$(cat "$S") || die "cannot read $S"
        echo "The drill was: $what"
        ;;
      restore)
        [ -s "$S" ] || die "no drill recorded: nothing to restore"
        k patch application opslab-app -n argocd --type merge -p '{"operation":{"initiatedBy":{"username":"opslab"},"sync":{"syncStrategy":{"apply":{"force":true}},"syncOptions":["CreateNamespace=true"]}}}' || die "could not start the repairing sync"
        rm -f "$S" || die "cannot remove $S"
        ok "sync requested: live state returns to git. Check: ./day10/gitops.sh status"
        ;;
      *) die "drill inject|reveal|restore" ;;
    esac
    ;;

  down)
    need_docker
    command -v kind >/dev/null 2>&1 || die "kind: not found"
    if cluster_exists; then
      kind delete cluster --name "$CLUSTER" || die "kind delete failed"
    else
      echo "cluster $CLUSTER is not there: nothing to delete"
    fi
    if docker image inspect "$IMAGE" >/dev/null 2>&1; then docker rmi "$IMAGE" || die "docker rmi failed"; fi
    rm -rf "$OUT" || die "cannot remove $OUT"
    ok "removed cluster $CLUSTER, image $IMAGE and $OUT. Your GitHub repository is yours to delete."
    ;;
esac
