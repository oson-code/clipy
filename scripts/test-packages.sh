#!/usr/bin/env bash
# Tests the packages in dist/ on a clean container of each release they support: installs the
# .deb with apt and the .tar.gz with install.sh, and starts clipy (run through `make test-dist`,
# after `make dist`). Needs Docker. The checks are in scripts/check-package.sh.
#   scripts/test-packages.sh [IMAGE...]     default: the images below
# ARCH=arm64 tests the arm64 packages, under QEMU emulation on another CPU (make test-dist-arm64).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Keep in step with the test matrix in .github/workflows/release.yml.
IMAGES=(ubuntu:22.04 ubuntu:24.04 ubuntu:26.04 debian:12 debian:13)
[ $# -eq 0 ] || IMAGES=("$@")

# Always named: an image pulled for one CPU must not stand in for the other.
PLATFORM=(--platform "linux/${ARCH:-$(dpkg --print-architecture)}")

LOGS="$ROOT/target/test-packages${ARCH:+-$ARCH}"
mkdir -p "$LOGS"
failed=()
for image in "${IMAGES[@]}"; do
    log="$LOGS/${image//[:\/]/-}.log"
    printf '%-14s ' "$image"
    if docker run --rm "${PLATFORM[@]}" \
        -v "$ROOT/dist:/dist:ro" \
        -v "$ROOT/scripts/check-package.sh:/check-package.sh:ro" \
        "$image" sh /check-package.sh /dist >"$log" 2>&1; then
        echo "ok"
    else
        echo "FAILED: $(grep -m1 '^FAIL' "$log" || tail -1 "$log")"
        echo "               log: $log"
        failed+=("$image")
    fi
done
[ ${#failed[@]} -eq 0 ] || { echo "Failed on: ${failed[*]}" >&2; exit 1; }
echo "Logs: $LOGS"
