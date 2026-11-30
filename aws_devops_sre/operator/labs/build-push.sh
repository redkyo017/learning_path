#!/usr/bin/env bash
# Build the app image (linux/arm64) from ../app, push it to account A's ECR repo (base layer
# output ecr_repo_url) and record the tag in labs/out/image_tag for tf.sh and up.sh.
#
#   build-push.sh [TAG]     TAG defaults to the git short hash (plus a time stamp when the app
#                           directory has uncommitted changes) or, without git, a time stamp.
# ECR tags are immutable: a tag that already exists is refused. Needs Docker running.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"
# shellcheck source=lib/days.sh
. "$HERE/lib/days.sh"

usage() {
  cat <<'EOT'
usage: build-push.sh [TAG]
Builds ../app for linux/arm64, pushes it to the base layer's ECR repository and writes the tag to
labs/out/image_tag. Refuses a tag that already exists (immutable). Docker must be running.
EOT
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -le 1 ] || { usage >&2; exit 2; }
tag=${1:-}
APP=$(cd "$HERE/../app" 2>/dev/null && pwd) || die "app directory not found next to labs/"
[ -f "$APP/Dockerfile" ] || die "no Dockerfile in $APP"

load_env
lab_clean_env
require_region
require_account A
OUT_DIR=$(lab_out_dir) || exit 1

command -v docker >/dev/null 2>&1 || die "docker not found on PATH. Install Docker Desktop and start it."
docker info >/dev/null 2>&1 || die "Docker is not running (docker info failed). Start Docker Desktop, wait until it says running, and retry."

url=$(tf_out base ecr_repo_url) || exit 1
[ -n "$url" ] && [ "$url" != null ] || die "the base layer has no ecr_repo_url yet. Run ./up.sh day1 first."
repo=${url#*/}
registry=${url%%/*}

if [ -z "$tag" ]; then
  tag=$(git -C "$APP" rev-parse --short HEAD 2>/dev/null) || tag=
  if [ -z "$tag" ]; then
    tag=$(date +%Y%m%d%H%M%S)
  elif [ -n "$(git -C "$APP" status --porcelain -- . 2>/dev/null)" ]; then
    tag=$tag-$(date +%H%M%S)
  fi
fi
case "$tag" in ''|[!A-Za-z0-9]*|*[!A-Za-z0-9_.-]*) die "tag '$tag' is not valid (starts with a letter or digit; then letters, digits, '.', '_' and '-')." ;; esac
[ "${#tag}" -le 128 ] || die "tag is longer than 128 characters."

# Immutable tags: refuse if it exists. Only "not found" means free; any other error is not a yes.
if out=$(aws_a ecr describe-images --repository-name "$repo" --image-ids "imageTag=$tag" --output json 2>&1); then
  die "tag '$tag' already exists in $repo and ECR tags are immutable. Pick another tag. (If that image is the one you want and only recording it failed earlier, write it yourself:  echo $tag > $OUT_DIR/image_tag )"
else
  case "$out" in
    *ImageNotFoundException*) ;;
    *) die "could not check whether tag '$tag' exists: $out" ;;
  esac
fi

echo "Logging in to $registry (password goes straight to docker, never printed)"
set -o pipefail
aws_a ecr get-login-password | docker login --username AWS --password-stdin "$registry" >/dev/null \
  || die "docker login to $registry failed."
set +o pipefail

echo "Building $url:$tag (linux/arm64)"
docker build --platform linux/arm64 -t "$url:$tag" "$APP" || die "docker build failed."
echo "Pushing $url:$tag"
docker push "$url:$tag" || die "docker push failed. Nothing was recorded in $OUT_DIR/image_tag. (If the push actually finished, record it:  echo $tag > $OUT_DIR/image_tag )"

umask 077
mkdir -p "$OUT_DIR" || die "cannot create $OUT_DIR"
printf '%s\n' "$tag" > "$OUT_DIR/image_tag.tmp" && mv "$OUT_DIR/image_tag.tmp" "$OUT_DIR/image_tag" || die "pushed $url:$tag but cannot write $OUT_DIR/image_tag. Record it yourself:  echo $tag > $OUT_DIR/image_tag"
ok "pushed $url:$tag and recorded it in $OUT_DIR/image_tag"
