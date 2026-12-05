#!/usr/bin/env bash
# Builds the mongod or mongosh images with apko from the published apk repository.
# Usage: ./images.sh <version> test             build both variants for this host and smoke test them
#        ./images.sh <version> publish <image> <tag>...   push both variants, -dev adds its suffix
# NAME picks the image, mongod (default) or mongosh, and <version> is that package's version.
# For mongod the version also picks the MongoDB line, mongod-9.0 for 9.0.8-r0.
# REPO overrides the apk repository, a URL or a local directory such as publish.sh's site/.
set -euo pipefail

APKO=cgr.dev/chainguard/apko@sha256:627d5cb31ef831748e2ae3528a0d7760276f823a6efc4f31b3a4cb87223fee73
VARIANTS=("" "-dev")
NAME="${NAME:-mongod}"
# The server the mongosh image is tested against.
MONGOD_IMAGE="${MONGOD_IMAGE:-ghcr.io/jaturu/mongod:8.0}"

[ $# -ge 2 ] || { echo "usage: $0 <version> test|publish [<image> <tag>...]" >&2; exit 2; }
version="$1" mode="$2"; shift 2
line="$(echo "$version" | cut -d. -f1,2)"
case "$NAME" in mongod|mongosh) ;; *) echo "unknown image: $NAME" >&2; exit 2 ;; esac
cd "$(dirname "$0")"
repo="${REPO:-https://jaturu.github.io/mongodb-wolfi}"

rm -rf work-images && mkdir -p work-images
cp mongodb-wolfi.rsa.pub work-images/
mounts=(-v "$PWD/work-images":/work -w /work -e HOME=/work)
if [ -d "$repo" ]; then
    mounts+=(-v "$(realpath "$repo")":/repo:ro)
    repo=/repo
fi
[ -z "${DOCKER_CONFIG:-}" ] || mounts+=(-v "$DOCKER_CONFIG":/docker:ro -e DOCKER_CONFIG=/docker)
apko() { docker run --rm --user "$(id -u):$(id -g)" "${mounts[@]}" "$APKO" "$@"; }

# Each variant's config, with its package versions locked so tests and publishing match.
for v in "${VARIANTS[@]}"; do
    sed -e "s#@VERSION@#$version#" -e "s#@LINE@#$line#" -e "s#@REPO@#$repo#" "images/$NAME$v.apko.yaml" > "work-images/$NAME$v.yaml"
    apko lock "$NAME$v.yaml" --output "$NAME$v.lock.json"
done

# The client image against a running mongod: mongosh, then a dump and restore with the tools.
smoke_mongosh() {
    local img="$1" cid out
    cid="$(docker run -d "$MONGOD_IMAGE")"
    trap 'docker rm -f "$cid" >/dev/null' RETURN
    [ "$(docker inspect -f '{{.Config.User}}' "$img")" = 65532 ] || { echo "$img: not running as 65532" >&2; return 1; }
    for _ in $(seq 60); do
        docker run --rm --network "container:$cid" "$img" --quiet --eval 'db.adminCommand({ping: 1}).ok' \
            >/dev/null 2>&1 && break
        sleep 1
    done
    out="$(docker run --rm --network "container:$cid" "$img" --quiet mongodb://127.0.0.1:27017/smoke \
        --eval 'db.t.insertMany([{x: 1}, {x: 2}]); print(db.t.countDocuments(), db.version())')"
    echo "smoke: $out"
    [ "${out%% *}" = 2 ] || { echo "$img: unexpected mongosh output" >&2; return 1; }
    docker run --rm --network "container:$cid" --entrypoint mongodump "$img" \
        --uri mongodb://127.0.0.1:27017 --db smoke --archive --gzip > work-images/smoke.archive
    docker run --rm -i --network "container:$cid" --entrypoint mongorestore "$img" \
        --uri mongodb://127.0.0.1:27017 --archive --gzip --nsFrom 'smoke.*' --nsTo 'restored.*' < work-images/smoke.archive
    out="$(docker run --rm --network "container:$cid" "$img" --quiet mongodb://127.0.0.1:27017/restored \
        --eval 'print(db.t.countDocuments())')"
    [ "$out" = 2 ] || { echo "$img: restore did not bring back the data" >&2; return 1; }
    echo "smoke: mongodump and mongorestore round trip"
}

smoke() {
    local img="$1" cid port=27099
    cid="$(docker run -d -p "127.0.0.1:$port:27017" "$img")"
    trap 'docker rm -f "$cid" >/dev/null' RETURN
    for _ in $(seq 60); do
        docker logs "$cid" 2>&1 | grep -q 'Waiting for connections' && break
        sleep 1
    done
    [ "$(docker inspect -f '{{.Config.User}}' "$img")" = 999 ] || { echo "$img: not running as 999" >&2; return 1; }
    [ -d work-images/venv ] || { python3 -m venv work-images/venv && work-images/venv/bin/pip -q install pymongo==4.10.1; }
    work-images/venv/bin/python - "$port" <<'PY'
import sys, pymongo
c = pymongo.MongoClient(f"mongodb://127.0.0.1:{sys.argv[1]}", serverSelectionTimeoutMS=30000)
assert c.admin.command("ping")["ok"] == 1
c.smoke.t.insert_one({"x": 1})
assert c.smoke.t.find_one({"x": 1})["x"] == 1
print("smoke:", c.server_info()["version"])
PY
    smoke_auth "$img"
}

# With MONGO_INITDB_ROOT_*, the first start creates the root user and access control is on.
smoke_auth() {
    local img="$1" cid port=27098
    cid="$(docker run -d -p "127.0.0.1:$port:27017" -e MONGO_INITDB_ROOT_USERNAME=smoke \
        -e MONGO_INITDB_ROOT_PASSWORD=smoke-password "$img")"
    trap 'docker rm -f "$cid" >/dev/null' RETURN
    for _ in $(seq 60); do
        docker logs "$cid" 2>&1 | grep -q 'created root user' && break
        sleep 1
    done
    work-images/venv/bin/python - "$port" <<'PY'
import sys, pymongo
url = f"127.0.0.1:{sys.argv[1]}"
anon = pymongo.MongoClient(f"mongodb://{url}", serverSelectionTimeoutMS=30000)
try:
    anon.smoke.t.insert_one({"x": 1})
    sys.exit("smoke: write without a user was allowed")
except pymongo.errors.OperationFailure:
    pass
c = pymongo.MongoClient(f"mongodb://smoke:smoke-password@{url}/?authSource=admin", serverSelectionTimeoutMS=30000)
c.smoke.t.insert_one({"x": 1})
print("smoke: root user created, access control on")
PY
}

case "$mode" in
test)
    case "$(uname -m)" in x86_64) arch=x86_64 ;; aarch64|arm64) arch=aarch64 ;; esac
    for v in "${VARIANTS[@]}"; do
        apko build --lockfile "$NAME$v.lock.json" --arch "$arch" "$NAME$v.yaml" "$NAME-test:latest$v" "$NAME$v.tar"
        img="$(docker load -i "work-images/$NAME$v.tar" | sed -n 's/^Loaded image: //p' | tail -1)"
        echo "testing $img"
        if [ "$NAME" = mongosh ]; then smoke_mongosh "$img"; else smoke "$img"; fi
        if [ "$v" = -dev ]; then
            docker run --rm --entrypoint sh "$img" -c 'apk --version && id -u'
        fi
    done
    ;;
publish)
    [ $# -ge 2 ] || { echo "publish needs <image> and at least one tag" >&2; exit 2; }
    image="$1"; shift
    for v in "${VARIANTS[@]}"; do
        refs=()
        for t in "$@"; do refs+=("$image:$t$v"); done
        mkdir -p "work-images/sbom$v"
        apko publish --lockfile "$NAME$v.lock.json" --sbom-path "sbom$v" --image-refs "refs$v.txt" \
            "$NAME$v.yaml" "${refs[@]}"
        cat "work-images/refs$v.txt"
    done
    ;;
*) echo "unknown mode: $mode" >&2; exit 2 ;;
esac
