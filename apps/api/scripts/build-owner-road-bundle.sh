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
# The official npm binary requires a newer glibc than Render's Debian 12.
# Use the amd64 binaries and musl libraries from the official v6.0.0 OCI
# manifest sha256:5116c66d814485be70bc7b239be890e4d36f62b1025a2f1c8139c20fa2697309.
registry='https://ghcr.io/v2/project-osrm/osrm-backend'
token="$(curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 30 \
  'https://ghcr.io/token?scope=repository:project-osrm/osrm-backend:pull' | jq -er '.token')"
mkdir oci output output/lib
for digest in \
  1f3e46996e2966e4faa5846e56e76e3748b7315e2ded61476c24403d592134f0 \
  23402b19ad4eb0f6d978908b9aa0cc59ffe16cbd6ebb44b9becf29ae7c4d684a \
  a1df15249a280427d2aeabc7c31033b800eafb5e11edbb72b77b3f074d1a097b \
  37b8840bdcf4d7624cbd68d21ca15a4c81f9062f3a5e5d777ff22ce3ff91fa97
do
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 120 \
    -H "Authorization: Bearer $token" "$registry/blobs/sha256:$digest" -o layer.tgz
  printf '%s  %s\n' "$digest" layer.tgz | sha256sum -c -
  tar -xzf layer.tgz -C oci --no-same-owner --no-same-permissions
done
unset token
curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 120 \
  'https://codeload.github.com/Project-OSRM/osrm-backend/tar.gz/refs/tags/v6.0.0' -o osrm-profiles.tar.gz
printf '%s  %s\n' 369192672c0041600740c623ce961ef856e618878b7d28ae5e80c9f6c2643031 osrm-profiles.tar.gz | sha256sum -c -
tar -xzf osrm-profiles.tar.gz osrm-backend-6.0.0/profiles osrm-backend-6.0.0/LICENSE.TXT
install -m 0755 oci/lib/ld-musl-x86_64.so.1 output/lib/
for lib in libboost_program_options.so.1.84.0 libboost_iostreams.so.1.84.0 \
  libboost_thread.so.1.84.0 libboost_date_time.so.1.84.0 libz.so.1 libbz2.so.1 \
  liblzma.so.5 libzstd.so.1 libexpat.so.1 liblua-5.4.so.0 libstdc++.so.6 libgcc_s.so.1 \
  libtbb.so.12 libtbbmalloc.so.2 libtbbmalloc_proxy.so.2
do
  install -m 0644 "oci/usr/lib/$lib" "output/lib/$lib"
done
run_osrm() {
  env -u LD_LIBRARY_PATH -u LD_PRELOAD "$scratch/output/lib/ld-musl-x86_64.so.1" \
    --library-path "$scratch/output/lib" "$@"
}
cp -- "$asset" output/roads.osm.pbf
run_osrm oci/usr/local/bin/osrm-extract --threads 2 -p osrm-backend-6.0.0/profiles/car.lua output/roads.osm.pbf
run_osrm oci/usr/local/bin/osrm-partition --threads 2 output/roads.osrm
run_osrm oci/usr/local/bin/osrm-customize --threads 2 output/roads.osrm
install -m 0755 oci/usr/local/bin/osrm-routed output/osrm-routed
install -m 0644 osrm-backend-6.0.0/LICENSE.TXT output/OSRM-LICENSE.txt
install -m 0644 "$api/road-data/README.md" output/OPENSTREETMAP-ATTRIBUTION.md
rm -- output/roads.osm.pbf
test -s output/roads.osrm.properties
test "$(run_osrm output/osrm-routed --version)" = v6.0.0
mv -T -- output "$bundle"
echo 'SCC_OWNER_ROAD_BUNDLE_READY (regional, no feature enabled)'
