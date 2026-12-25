#!/usr/bin/env bash
# Requires a local healthy SHA image. Only operates on a fresh test project.
set -euo pipefail
cd "$(dirname "$0")/.."
base=${1:?pass a built visit-counter:<SHA> image}
[[ $base =~ ^visit-counter:[0-9a-f]{40}$ ]]
docker image inspect "$base" >/dev/null
export DEPLOY_PROJECT="vc-test-$(date +%s)-$RANDOM"
export APP_PORT=${TEST_PORT:-15555}
export DEPLOY_STATE_DIR=${DEPLOY_STATE_DIR:-/var/lib/visit-counter-deploy}
dir=$DEPLOY_STATE_DIR/$DEPLOY_PROJECT
echo "Testing $DEPLOY_PROJECT, records in $dir"
compose() { docker compose -p "$DEPLOY_PROJECT" -f compose.yaml "$@"; }
deploy() { bash scripts/deploy.sh "$@"; }
expect_exit() {
    local expected=$1 rc=0
    shift
    deploy "$@" || rc=$?
    echo "exit=$rc expected=$expected"
    [[ $rc == "$expected" ]]
}
check_app() {
    local cid
    cid=$(compose ps -q app)
    [[ $(docker inspect -f '{{.Config.Image}} {{.State.Health.Status}}' "$cid") == "$1 healthy" ]]
    compose exec -T app python - "$2" <<'PY'
import sys
from urllib.request import urlopen

def get(path):
    with urlopen("http://127.0.0.1:5000/" + path, timeout=3) as response:
        return response.read().decode()

assert get("healthz") == "ok"
assert f'data-testid="visit-count">{sys.argv[1]}</p>' in get("")
print("healthz OK, count =", sys.argv[1])
PY
}

# Test-only tags are hashes of fixture names, never overwrite real Git tags.
fixture() { echo "visit-counter:$(echo "$DEPLOY_PROJECT-$1" | git hash-object --stdin)"; }
new=$(fixture upgrade)
bad=$(fixture unhealthy)
missing=$(fixture missing)
docker build -q -t "$new" - <<EOF
FROM $base
LABEL test.version="upgrade"
EOF
# Only this throwaway image listens on the wrong port for the health probe.
docker build -q -t "$bad" - <<EOF
FROM $base
CMD ["python", "-c", "from app import create_app; create_app().run(port=5001)"]
EOF

expect_exit 2
expect_exit 2 "$missing"
# A directory named versions must never turn a failed state update into a success.
invalid=$(mktemp -d)
mkdir -p "$invalid/$DEPLOY_PROJECT/versions"
DEPLOY_STATE_DIR=$invalid expect_exit 2 "$base"
[[ -z $(compose ps -a -q app) ]]
deploy "$base"
check_app "$base" 1
redis=$(compose ps -q redis)
deploy "$new"
check_app "$new" 2
read -r current id previous < "$dir/versions"
[[ $current == "$new" && $previous == "$base" ]]
# Simulate another build replacing the test SHA tag.
docker image tag "$base" "$new"
pinned="visit-counter-rollback/$DEPLOY_PROJECT:${new#*:}"
DEPLOY_TIMEOUT=15 expect_exit 1 "$bad"
grep -Fq "result=failed target=$new rollback=success" "$dir/history.log"
[[ $(cat "$dir/versions") == "$current $id $previous" ]]
check_app "$pinned" 3
[[ $(compose ps -q redis) == "$redis" ]]

# Simulate lost and inconsistent state in a separate directory.
scratch=$(mktemp -d)
mkdir "$scratch/$DEPLOY_PROJECT"
versions=$scratch/$DEPLOY_PROJECT/versions
DEPLOY_STATE_DIR=$scratch expect_exit 2 "$base"
echo "$missing $id -" > "$versions"
DEPLOY_STATE_DIR=$scratch expect_exit 2 "$base"
echo "$base $(docker image inspect -f '{{.Id}}' "$base") -" > "$versions"
DEPLOY_STATE_DIR=$scratch expect_exit 2 "$base"
printf '%s %s %s\nextra\n' "$current" "$id" "$previous" > "$versions"
DEPLOY_STATE_DIR=$scratch expect_exit 2 "$base"
check_app "$pinned" 4
deploy "$base"
check_app "$base" 5
compose stop
echo "PASS: $DEPLOY_PROJECT (containers stopped, volumes retained)"
