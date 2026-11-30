#!/usr/bin/env bash
# Day 11 helper: Ansible against a local container, CDK synth (no deploy), and reading a CodePipeline definition. No AWS, no account.
#
#   iac.sh check                       Docker, Python 3.13+, Node 20+ present? (read only)
#   iac.sh ansible-setup               venv under labs/out/day11 with pinned ansible-core and community.docker
#   iac.sh target up|show|drift        the target container (python:3.13-slim-bookworm); show lists files; drift edits the config inside it
#   iac.sh play [ansible-playbook args]   run ansible/site.yml (add --check --diff to preview)
#   iac.sh idem                        run site.yml twice; exit 0 only if the second run reports changed=0
#   iac.sh naive                       run ansible/naive.yml (the draft that is not idempotent)
#   iac.sh cdk-synth                   copy cdk/ to labs/out/day11/cdk, npm ci, synth with credentials removed and lookups forbidden
#   iac.sh compare                     resource types in the synthesized template next to the ones in terraform/main.tf
#   iac.sh pipeline-check [FILE]       validate pipeline/pipeline.json (or FILE) and print its stages
#   iac.sh notes-check FILE            list the pipeline keys your notes do not mention
#   iac.sh down [--image]              remove the container and labs/out/day11 (--image also removes the Python image)
# Not run against Docker by its author; the tests use stubs. cdk synth, ansible (local connection), terraform validate and jq were run on the author's machine.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LABS=$(cd "$HERE/.." && pwd)
OUT=${DAY11_OUT:-$LABS/out/day11}
PY=${PYTHON:-python3.13}
VENV=$OUT/venv
COLL=$OUT/collections
TARGET=opslab-ansible-target
TIMAGE=python:3.13-slim-bookworm

die() { echo "ERROR: $*" >&2; exit 1; }
ok() { echo "OK: $*"; }
usage() { sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

case "${1:-}" in
  '') echo "Usage:" >&2; usage >&2; exit 2 ;;
  -h|--help) echo "Usage:"; usage; exit 0 ;;
  check|ansible-setup|target|play|idem|naive|cdk-synth|compare|pipeline-check|notes-check|down) ;;
  *) echo "Usage:" >&2; usage >&2; exit 2 ;;
esac
cmd=$1; shift

case "$OUT" in
  *..*) die "DAY11_OUT must not contain '..': down deletes it" ;;
  */out/day11) ;;
  *) die "DAY11_OUT must end in /out/day11 ($OUT): down deletes that folder, so any other path is refused" ;;
esac

need_docker() { docker info >/dev/null 2>&1 || die "Docker is not running. Start Docker Desktop and rerun."; }
need_venv() { [ -x "$VENV/bin/ansible-playbook" ] || die "no Ansible yet: run ./day11/iac.sh ansible-setup"; }
need_target() {
  local running
  running=$(docker inspect -f '{{.State.Running}}' "$TARGET" 2>/dev/null) || die "the target container is not there: run ./day11/iac.sh target up"
  [ "$running" = true ] || die "the target container is not running: run ./day11/iac.sh target up"
}
run_play() {
  local book=$1; shift
  ( cd "$HERE/ansible" && ANSIBLE_CONFIG="$HERE/ansible/ansible.cfg" ANSIBLE_COLLECTIONS_PATH="$COLL" "$VENV/bin/ansible-playbook" -i "$HERE/ansible/inventory.ini" "$book" "$@" )
}
recap_changed() { printf '%s\n' "$1" | /usr/bin/grep -o 'changed=[0-9]*' | tail -n 1; }

case "$cmd" in
  check)
    need_docker
    command -v "$PY" >/dev/null 2>&1 || die "$PY: not found (brew install python@3.13, or set PYTHON=...)"
    "$PY" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 13) else 1)' || die "Python 3.13 or newer is needed for ansible-core 2.22 (set PYTHON to it)"
    command -v node >/dev/null 2>&1 || die "node: not found (brew install node)"
    command -v npm >/dev/null 2>&1 || die "npm: not found (it comes with node)"
    major=$(node -p 'process.versions.node.split(".")[0]') || die "node failed"
    [ "$major" -ge 20 ] 2>/dev/null || die "Node 20 or newer is needed for aws-cdk-lib (found major $major)"
    command -v jq >/dev/null 2>&1 || die "jq: not found (brew install jq)"
    ok "Docker answers; Python 3.13+, Node 20+, npm and jq are present. Terraform is optional (only for the validate step)."
    ;;

  ansible-setup)
    need_docker
    "$PY" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 13) else 1)' || die "Python 3.13 or newer is needed (set PYTHON to it)"
    mkdir -p "$OUT" || die "cannot create $OUT"
    [ -x "$VENV/bin/pip" ] || "$PY" -m venv "$VENV" || die "venv failed"
    "$VENV/bin/pip" install -r "$HERE/ansible/requirements.txt" || die "pip install failed"
    "$VENV/bin/ansible-galaxy" collection install -r "$HERE/ansible/requirements.yml" -p "$COLL" || die "collection install failed"
    ok "Ansible installed under $VENV (collections in $COLL)"
    ;;

  target)
    need_docker
    case "${1:-}" in
      up)
        running=$(docker inspect -f '{{.State.Running}}' "$TARGET" 2>/dev/null) || running=
        if [ "$running" = true ]; then
          echo "$TARGET is already running"
        else
          docker rm -f "$TARGET" >/dev/null 2>&1 || true
          docker run -d --name "$TARGET" --label opslab=day11 "$TIMAGE" sleep infinity || die "docker run failed (image pull needs the network)"
        fi
        ok "target container $TARGET (image $TIMAGE)"
        ;;
      show)
        need_target
        docker exec "$TARGET" sh -c 'set -e; ls -l /opt/opslab; echo ---; cat /opt/opslab/opslab.conf; echo ---; if [ -d /opt/opslab-naive ]; then ls -l /opt/opslab-naive; cat /opt/opslab-naive/opslab.env; else echo "(no /opt/opslab-naive: naive.yml has not run)"; fi' || die "docker exec failed (has the playbook run yet?)"
        ;;
      drift)
        need_target
        docker exec "$TARGET" sh -c 'echo log_level=debug >> /opt/opslab/opslab.conf' || die "docker exec failed (has the playbook run yet?)"
        ok "the target was changed by hand"
        ;;
      *) die "target up|show|drift" ;;
    esac
    ;;

  play)
    need_docker; need_venv; need_target
    run_play site.yml "$@" || die "ansible-playbook failed"
    ;;

  idem)
    need_docker; need_venv; need_target
    first=$(run_play site.yml 2>&1) || { printf '%s\n' "$first"; die "first run failed"; }
    second=$(run_play site.yml 2>&1) || { printf '%s\n' "$second"; die "second run failed"; }
    printf '%s\n' "$second"
    n=$(recap_changed "$second")
    if [ "$n" = "changed=0" ]; then
      ok "second run reports changed=0: the playbook is idempotent"
    else
      die "NOT idempotent: the second run reported ${n:-no recap}. Find the task that says changed in the output above."
    fi
    ;;

  naive)
    need_docker; need_venv; need_target
    run_play naive.yml || die "naive playbook failed"
    ;;

  cdk-synth)
    command -v npm >/dev/null 2>&1 || die "npm: not found"
    W=$OUT/cdk
    mkdir -p "$W" || die "cannot create $W"
    rm -rf "${W:?}/bin" "${W:?}/lib" "${W:?}/cdk.out" || die "cannot clean $W"
    cp -R "$HERE/cdk/bin" "$HERE/cdk/lib" "$HERE/cdk/package.json" "$HERE/cdk/package-lock.json" "$HERE/cdk/cdk.json" "$W/" || die "copy failed"
    ( cd "$W" && env -u AWS_PROFILE -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN -u AWS_DEFAULT_REGION -u AWS_REGION -u CDK_DEFAULT_ACCOUNT -u CDK_DEFAULT_REGION AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_EC2_METADATA_DISABLED=true npm ci --no-audit --no-fund --ignore-scripts ) || die "npm ci failed (it needs the network once)"
    ( cd "$W" && env -u AWS_PROFILE -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN -u AWS_DEFAULT_REGION -u AWS_REGION -u CDK_DEFAULT_ACCOUNT -u CDK_DEFAULT_REGION AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_EC2_METADATA_DISABLED=true npm run synth ) || die "synth failed"
    T=$W/cdk.out/OpslabDay11.template.json
    [ -s "$T" ] || die "no template at $T"
    echo "resources in the synthesized template:"
    jq -r '.Resources | to_entries[] | "  " + .key + "  " + .value.Type' "$T" || die "template is not JSON"
    ok "synth finished with no credentials and no lookups. Template: $T"
    ;;

  compare)
    T=$OUT/cdk/cdk.out/OpslabDay11.template.json
    [ -s "$T" ] || die "no synthesized template yet: run ./day11/iac.sh cdk-synth"
    echo "CDK (CloudFormation) resource types:"
    jq -r '.Resources[].Type' "$T" | sort | sed 's/^/  /' || die "template is not JSON"
    echo "Terraform resource types (terraform/main.tf):"
    /usr/bin/grep -E '^resource "' "$HERE/terraform/main.tf" | sed -e 's/^resource "\([a-z0-9_]*\)".*/\1/' | sort | sed 's/^/  /'
    echo "Different counts are normal: Terraform has one resource per setting, CDK folds some into the bucket and adds the policy."
    ;;

  pipeline-check)
    f=${1:-$HERE/pipeline/pipeline.json}
    [ -s "$f" ] || die "no such file: $f"
    jq -e '.pipeline.stages | length > 0' "$f" >/dev/null 2>&1 || die "$f is not a pipeline definition (needs .pipeline.stages)"
    ids=$(/usr/bin/grep -o '[0-9]\{12\}' "$f" | sort -u | /usr/bin/grep -v -x -e 111111111111 -e 222222222222)
    [ -z "$ids" ] || die "an account id in $f is not a placeholder (use 111111111111 or 222222222222)"
    echo "stage / action / category / provider"
    jq -r '.pipeline.stages[] | .name as $s | .actions[] | "  " + $s + " / " + .name + " / " + .actionTypeId.category + " / " + .actionTypeId.provider' "$f" || die "could not list the stages"
    ok "$f parses and holds only placeholder account ids"
    ;;

  notes-check)
    f=${1:-}
    [ -s "$f" ] || die "notes-check needs your notes file"
    miss=0
    for key in roleArn artifactStore pipelineType executionMode ConnectionArn FullRepositoryId BranchName OutputArtifactFormat DetectChanges triggers ProjectName CustomData ClusterName ServiceName FileName DeploymentTimeout; do
      if ! /usr/bin/grep -q -F -- "$key" "$f"; then echo "missing: $key"; miss=1; fi
    done
    [ "$miss" -eq 0 ] || exit 1
    ok "every key of the definition is mentioned in your notes"
    ;;

  down)
    need_docker
    docker rm -f "$TARGET" >/dev/null 2>&1 || true
    if docker inspect "$TARGET" >/dev/null 2>&1; then die "the container $TARGET is still there: stop it in Docker Desktop, then rerun"; fi
    rm -rf "${OUT:?}" || die "cannot remove $OUT"
    if [ "${1:-}" = --image ]; then
      docker rmi "$TIMAGE" || echo "image $TIMAGE was not removed (in use or already gone)"
    fi
    ok "removed container $TARGET and $OUT"
    ;;
esac
