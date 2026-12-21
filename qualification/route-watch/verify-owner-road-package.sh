#!/usr/bin/env bash
set -euo pipefail
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo/apps/api"
tmp="$(mktemp -d)"
api=''
cleanup() {
  if [[ -n "$api" ]]; then kill -TERM "$api" 2>/dev/null || true; wait "$api" || true; fi
  if [[ "$tmp" == /tmp/* ]]; then rm -rf -- "$tmp"; fi
}
trap cleanup EXIT
if curl -sS --max-time 1 http://127.0.0.1:5000/ -o /dev/null 2>/dev/null; then echo "Existing listener owns port 5000" >&2; exit 1; fi
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
NODE="$(command -v node)"
base="http://127.0.0.1:$port"
wait_live() {
 for _ in {1..50}; do
   if curl -fsS --max-time 1 "$base/api/health/live" > "$tmp/health.json" 2>/dev/null; then return 0; fi
   kill -0 "$api"
   sleep 0.1
 done
 return 1
}
expected404() { [[ "$(curl -sS --max-time 2 -o /dev/null -w '%{http_code}' -X POST "$base/api/vehicles/owner-position-history-road-estimate")" == 404 ]]; }
stop_api() { kill -TERM "$api"; wait "$api"; api=''; }
env -i PATH="$PATH" TZ=UTC PORT="$port" SCC_REVISION='router-package-closed-proof' \
 SCC_ROUTER_PROCESS_ENABLED=true SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED=false SCC_OWNER_ROUTE_ROUTER=osrm-loopback \
 "$NODE" scripts/start-road-ready.mjs > "$tmp/closed.log" 2>&1 &
api=$!
wait_live; grep -q 'router-package-closed-proof' "$tmp/health.json"; expected404
if curl -sS --max-time 1 http://127.0.0.1:5000/ -o /dev/null 2>/dev/null; then echo "Closed gate started the router" >&2; exit 1; fi
stop_api
env -i PATH="$PATH" TZ=UTC PORT="$port" SCC_REVISION='router-package-local-proof' \
 SCC_ROUTER_PROCESS_ENABLED=true SCC_OWNER_HISTORY_ROAD_ESTIMATE_ENABLED=true SCC_OWNER_ROUTE_ROUTER=osrm-loopback \
 "$NODE" scripts/start-road-ready.mjs > "$tmp/enabled.log" 2>&1 &
api=$!
wait_live
route=''
for _ in {1..40}; do
  route="$(curl -fsS --max-time 1 'http://127.0.0.1:5000/nearest/v1/driving/100.124,15.7013?number=1' 2>/dev/null || true)"
  [[ "$route" == *'"code":"Ok"'* ]] && break
  sleep 0.1
done
[[ "$route" == *'"code":"Ok"'* ]]
expected404 # No DB/owner store in this proof, even with the process running.
child="$(pgrep -P "$api" -x osrm-routed)"
[[ "$child" =~ ^[0-9]+$ ]]
python3 - <<'SCC_VERIFY_BIND'
from pathlib import Path
v4, v6 = [], []
for name, array in (('tcp', v4), ('tcp6', v6)):
    path = Path('/proc/net') / name
    if path.exists():
        for line in path.read_text().splitlines()[1:]:
            columns = line.split()
            if len(columns) >= 4 and columns[1].endswith(':1388') and columns[3] == '0A':
                array.append(columns[1])
assert v4 == ['0100007F:1388'] and v6 == [], 'Router must listen only on 127.0.0.1:5000'
SCC_VERIFY_BIND
kill -TERM "$child"
for _ in {1..25}; do
  if ! kill -0 "$child" 2>/dev/null; then break; fi
  sleep 0.1
done
! kill -0 "$child" 2>/dev/null
wait_live; grep -q 'router-package-local-proof' "$tmp/health.json"; expected404
stop_api
echo 'SCC_OWNER_ROAD_PACKAGE_CLOSED_OK LOCAL_LOOPBACK_GRAPH_OK API_HEALTH_AFTER_ROUTER_STOP_OK'
