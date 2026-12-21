#!/usr/bin/env bash
set -euo pipefail

api="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$api"
[[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] || { echo 'Road bundle requires Linux x86_64' >&2; exit 1; }
asset="$api/road-data/nakhon-sawan-banphot-roads.osm.pbf"
[[ -f "$asset" ]] || { echo 'Pinned regional road data is missing' >&2; exit 1; }
printf '%s  %s\n' 9fbb7e7103f80487b10018cae73c42ee9f62a211521d4984506c7ec523a135e6 "$asset" | sha256sum -c -
bundle="$api/.owner-road-bundle"
[[ ! -e "$bundle" ]] || { echo 'Use a fresh checkout or remove only the generated bundle before rebuilding' >&2; exit 1; }
scratch="$(mktemp -d "$api/.owner-road-build.XXXXXXXX")"
cleanup() { if [[ -n "$scratch" && "$scratch" == "$api"/.owner-road-build.* ]]; then rm -rf -- "$scratch"; fi; }
trap cleanup EXIT
cd "$scratch"
curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 120 \
  'https://github.com/Project-OSRM/osrm-backend/releases/download/v6.0.0/node_osrm-v6.0.0-8-linux-x64-Release.tar.gz' -o osrm-linux.tar.gz
curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 120 \
  'https://codeload.github.com/Project-OSRM/osrm-backend/tar.gz/refs/tags/v6.0.0' -o osrm-profiles.tar.gz
printf '%s  %s\n' \
  b761547ae9e79856db92a97f125f0a4b21daba68a214fba1bec3ac84f95c59fb osrm-linux.tar.gz \
  369192672c0041600740c623ce961ef856e618878b7d28ae5e80c9f6c2643031 osrm-profiles.tar.gz | sha256sum -c -
tar -xzf osrm-linux.tar.gz binding_napi_v8/osrm-routed binding_napi_v8/osrm-extract \
  binding_napi_v8/osrm-partition binding_napi_v8/osrm-customize
tar -xzf osrm-profiles.tar.gz osrm-backend-6.0.0/profiles osrm-backend-6.0.0/LICENSE.TXT
mkdir output
cp -- "$asset" output/roads.osm.pbf
binding_napi_v8/osrm-extract --threads 2 -p osrm-backend-6.0.0/profiles/car.lua output/roads.osm.pbf
binding_napi_v8/osrm-partition --threads 2 output/roads.osrm
binding_napi_v8/osrm-customize --threads 2 output/roads.osrm
install -m 0755 binding_napi_v8/osrm-routed output/osrm-routed
install -m 0644 osrm-backend-6.0.0/LICENSE.TXT output/OSRM-LICENSE.txt
install -m 0644 "$api/road-data/README.md" output/OPENSTREETMAP-ATTRIBUTION.md
rm -- output/roads.osm.pbf
test -s output/roads.osrm.properties
test "$(output/osrm-routed --version)" = v6.0.0
mv -T -- output "$bundle"
echo 'SCC_OWNER_ROAD_BUNDLE_READY (regional, no feature enabled)'
