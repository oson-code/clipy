#!/usr/bin/env bash
# Builds the packages for one CPU, such as arm64 on an x86_64 machine, in the Ubuntu 22.04
# container the release workflow builds in, into dist/ next to the ones `make dist` builds:
#   scripts/dist-docker.sh arm64        (make dist-arm64)
#   scripts/dist-docker.sh amd64
# Another CPU than this machine's runs under QEMU emulation, which is slow: a first arm64 build
# takes the better part of an hour. The first run registers QEMU with the kernel (a privileged
# container; it lasts until reboot). The build caches stay in Docker volumes clipy-dist-ARCH-*.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCH=${1:-}
case "$ARCH" in
    amd64 | arm64) PLATFORM=linux/$ARCH ;;
    *)
        echo "usage: $0 amd64|arm64" >&2
        exit 2
        ;;
esac
IMAGE=clipy-dist:$ARCH

if ! docker run --rm --platform "$PLATFORM" ubuntu:22.04 true >/dev/null 2>&1; then
    echo "Registering QEMU emulation for $ARCH"
    docker run --privileged --rm tonistiigi/binfmt --install "$ARCH"
fi

# The same packages as the build job in .github/workflows/release.yml.
docker build --platform "$PLATFORM" -t "$IMAGE" - <<'DOCKERFILE'
FROM ubuntu:22.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates curl git build-essential pkg-config \
        libgtk-3-dev libayatana-appindicator3-dev libxdo-dev \
    && rm -rf /var/lib/apt/lists/*
ENV RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/usr/local/cargo PATH=/usr/local/cargo/bin:$PATH
RUN curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain stable
WORKDIR /src
DOCKERFILE

# target/ and the cargo registry are volumes, so the build neither mixes with this machine's
# target/ nor starts from scratch each time. dist/ is the real one, given back to its owner.
docker run --rm --platform "$PLATFORM" \
    -v "$ROOT":/src \
    -v "clipy-dist-$ARCH-target":/src/target \
    -v "clipy-dist-$ARCH-registry":/usr/local/cargo/registry \
    "$IMAGE" bash -c "make dist && chown -R $(id -u):$(id -g) dist"
