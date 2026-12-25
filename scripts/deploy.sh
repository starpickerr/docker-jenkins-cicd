#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

die() { echo "deploy: $*" >&2; exit 2; }
valid_image() { [[ $1 =~ ^visit-counter:[0-9a-f]{40}$ ]]; }
[[ $# == 1 ]] && valid_image "$1" || die "usage: bash scripts/deploy.sh visit-counter:<40 hex SHA>"
candidate=$1
project=${DEPLOY_PROJECT:-visit-counter}
timeout=${DEPLOY_TIMEOUT:-60}
[[ $project =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "invalid project"
[[ $timeout =~ ^[1-9][0-9]{0,3}$ ]] || die "invalid timeout"
for tool in docker flock; do
    command -v "$tool" >/dev/null || die "missing $tool"
done
docker compose version >/dev/null || die "Docker Compose unavailable"

dir=${DEPLOY_STATE_DIR:-/var/lib/visit-counter-deploy}/$project
mkdir -p "$dir"
exec 9>"$dir/lock"
flock -n 9 || die "$project deployment already in progress"
state=$dir/versions
current=- previous=- current_id=-

record() {
    local line
    line="$(date -u +%FT%TZ) candidate=$candidate current=$current previous=$previous result=$1 target=${2:--} rollback=${3:--}"
    echo "$line"
    echo "$line" >> "$dir/history.log"
}

reject() {
    record rejected
    die "$@"
}

compose() { docker compose -p "$project" -f compose.yaml "$@"; }
backup_tag() { echo "visit-counter-rollback/$project:${1#*:}"; }
image_id() { docker image inspect --format '{{.Id}}' "$1"; }

# Wait on the app container's /healthz probe, never on the agent's localhost.
activate() {
    local ref=$1 id=$2 cid actual
    [[ $(image_id "$ref") == "$id" ]] || { echo "Image changed or missing: $ref" >&2; return 1; }
    APP_IMAGE="$ref" compose up -d --no-build --pull never --no-deps --force-recreate \
        --wait --wait-timeout "$timeout" app || return 1
    cid=$(compose ps -q app) || return 1
    [[ -n $cid ]] || return 1
    actual=$(docker inspect -f '{{.Config.Image}} {{.Image}} {{.State.Status}} {{.State.Health.Status}}' "$cid") || return 1
    echo "Observed $actual"
    [[ $actual == "$ref $id running healthy" ]]
}

if [[ -e $state || -L $state ]]; then
    [[ -f $state && ! -L $state ]] || reject "versions must be a regular file"
    mapfile -t lines < "$state" || die "cannot read versions"
    [[ ${#lines[@]} == 1 ]] || reject "expected one line in versions"
    read -r current current_id previous extra <<< "${lines[0]}"
    valid_image "$current" && [[ $current_id =~ ^sha256:[0-9a-f]{64}$ && -z $extra ]] &&
        { [[ $previous == - ]] || valid_image "$previous"; } || die "invalid versions"
fi
candidate_id=$(image_id "$candidate") || reject "candidate not available locally"
rollback=$current
cid=$(compose ps -q app) || reject "cannot query app"
if [[ $current != - ]]; then
    # A different branch may rebuild the same SHA and move its tag.
    if [[ $(image_id "$current" 2>/dev/null) != "$current_id" ]]; then
        rollback=$(backup_tag "$current")
        [[ $(image_id "$rollback") == "$current_id" ]] || reject "rollback image missing: $current"
    fi
    docker volume inspect "${project}_redis-data" >/dev/null || reject "Redis volume missing"
fi
if [[ -n $cid ]]; then
    actual=$(docker inspect -f '{{.Config.Image}} {{.Image}}' "$cid") || reject "cannot inspect app"
    if [[ $current == - ]]; then
        [[ $actual == "$candidate $candidate_id" ]] || reject "no versions file for existing app: $actual"
    else
        [[ $actual == "$current $current_id" || $actual == "$(backup_tag "$current") $current_id" ]] || reject "versions disagree with app: $actual"
    fi
fi

# Prepare the next record before touching the app. Only publish it after health checks.
prior=$current
if [[ $candidate == "$current" ]]; then prior=$previous; fi
pending=$(mktemp "$dir/versions.XXXXXX") || reject "cannot create temporary record"
trap 'rm -f -- "$pending"' EXIT
printf '%s %s %s\n' "$candidate" "$candidate_id" "$prior" > "$pending" || reject "cannot write versions"

record started
compose up -d --no-build --no-recreate --wait --wait-timeout "$timeout" redis ||
    reject "Redis unavailable, app unchanged"

if activate "$candidate" "$candidate_id"; then
    if docker image tag "$candidate_id" "$(backup_tag "$candidate")" &&
        mv -fT "$pending" "$state"; then
        current=$candidate
        previous=$prior
        record success
        exit 0
    fi
    echo "Cannot pin image or save versions" >&2
fi

echo "Candidate failed: $candidate" >&2
if [[ $current == - ]]; then
    compose stop app || echo "Could not stop failed app" >&2
    record failed - unavailable
    echo "No successful version to restore" >&2
    exit 1
fi
echo "Restoring $current" >&2
if activate "$rollback" "$current_id"; then
    record failed "$current" success
    exit 1
fi
record failed "$current" failed
echo "ROLLBACK FAILED: check $project immediately" >&2
exit 3
