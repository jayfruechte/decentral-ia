#!/bin/bash
# Runs a built image the way compose does, without a radio. usage: docker.sh IMAGE
set -euo pipefail
image=$1
url=http://127.0.0.1:8080
trap 'docker logs station 2>&1 | tail -20; docker rm -f station >/dev/null 2>&1; docker volume rm -f station-test >/dev/null 2>&1' EXIT

start() {
  docker rm -f station >/dev/null 2>&1 || true
  docker run -d --name station --network host -v station-test:/home/station/.decentral-ia "$image" "$@" >/dev/null
  for _ in $(seq 30); do curl -fs $url/api/state >/dev/null 2>&1 && return; sleep 1; done
  echo "The station didn't start"; exit 1
}
say() { curl -fs -H 'x-decentral: 1' -H 'content-type: application/json' -d "$2" "$url/api/$1"; }

start --demo
curl -fs $url/ | grep -q '<div id="root">' || { echo "No page"; exit 1; }
curl -fs $url/api/map | gzip -t
test "$(docker exec station id -u)" != 0 || { echo "Runs as root"; exit 1; }
docker exec station sh -c 'command -v rtl_fm && command -v multimon-ng'

# Only this computer can reach it.
address=$(hostname -I | cut -d' ' -f1)
if curl -s -m 3 "http://$address:8080/" >/dev/null; then echo "Reachable from the network"; exit 1; fi

# Reports outlive the container.
start
say messages '{"text": "#ROAD 41.60000,-93.62500 | Docker drill"}' >/dev/null
start
curl -fs $url/api/state | grep -q 'Docker drill' || { echo "The report was lost"; exit 1; }

# It stops when asked, without being killed.
docker stop -t 8 station >/dev/null
test "$(docker inspect -f '{{.State.ExitCode}}' station)" != 137 || { echo "Had to be killed"; exit 1; }
echo "Docker checks passed"
