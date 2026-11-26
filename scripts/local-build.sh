#!/usr/bin/env bash
# Builds the engine on this computer with Docker. Release files land in ./out.
#
#   BUILD_JOBS=6 scripts/local-build.sh     parallel jobs (lower it if the build runs out of memory)
#   scripts/local-build.sh --clean          throw away the source and compiled files first
#
# The source and compiled files live in the Docker volume "yaproq-engine-build" (tens of GB), so a second
# run only rebuilds what changed. Remove it with: docker volume rm yaproq-engine-build yaproq-engine-ccache
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source engine.env

if [ "${1:-}" = "--clean" ]; then
  docker volume rm -f yaproq-engine-build >/dev/null
fi

docker build \
  --build-arg BASE_IMAGE="${BASE_IMAGE}" \
  --build-arg EMSDK_VERSION="${EMSDK_VERSION}" \
  -t yaproq-engine-builder .

mkdir -p out
docker run --rm \
  -v yaproq-engine-build:/build \
  -v yaproq-engine-ccache:/ccache \
  -v "$PWD/out:/output" \
  -e BUILD_JOBS="${BUILD_JOBS:-6}" \
  yaproq-engine-builder 2>&1 | tee out-build.log
