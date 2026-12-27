#!/usr/bin/env bash
# emqx-smoke.sh <image> <version>
# Starts three nodes of the image and waits until each of them sees all three running, in the
# free edition and in the expected version.
set -euo pipefail

IMAGE="${1:?image}"
VERSION="${2:?version}"
NET=emqx-smoke
NODES=(n1 n2 n3)

work="$(mktemp -d)"
cleanup() {
  docker rm -f "${NODES[@]/#/$NET-}" >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

echo 'smoke:smoke-secret' > "$work/api_keys.conf"
chmod 755 "$work"
docker network create "$NET" >/dev/null
for n in "${NODES[@]}"; do
  docker run -d --name "$NET-$n" --network "$NET" --network-alias "$n.$NET" \
    -v "$work/api_keys.conf:/api_keys.conf:ro" \
    -e EMQX_NODE_NAME="emqx@$n.$NET" \
    -e EMQX_NODE__COOKIE=smoke-cookie \
    -e EMQX_API_KEY__BOOTSTRAP_FILE=/api_keys.conf \
    -e EMQX_CLUSTER__DISCOVERY_STRATEGY=static \
    -e EMQX_CLUSTER__STATIC__SEEDS="[emqx@n1.$NET,emqx@n2.$NET,emqx@n3.$NET]" \
    "$IMAGE" >/dev/null
done

want="$(printf "running $VERSION Opensource\n%.0s" "${NODES[@]}")"
seen() {
  docker exec "$NET-$1" curl -sf -m 5 -u smoke:smoke-secret http://127.0.0.1:18083/api/v5/nodes |
    jq -r '.[] | "\(.node_status) \(.version) \(.edition)"'
}

for n in "${NODES[@]}"; do
  deadline=$((SECONDS + 180))
  until [ "$(seen "$n" 2>/dev/null)" = "$want" ]; do
    if ((SECONDS > deadline)); then
      echo "$n does not see three nodes. It sees:"
      seen "$n" || true
      docker logs --tail 50 "$NET-$n"
      exit 1
    fi
    sleep 2
  done
  echo "$n: three nodes, $VERSION, free edition"
done
