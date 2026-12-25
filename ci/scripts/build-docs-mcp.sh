#!/usr/bin/env bash
# Build the docs-mcp Docker image (minimal MCP server for Docs).
#
# Usage: ./ci/scripts/build-docs-mcp.sh
#        IMAGE_TAG=ghcr.io/org/mothertree-docs-mcp:0.1.0 PUSH=true ./ci/scripts/build-docs-mcp.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/paths.sh
source "${REPO_ROOT}/scripts/lib/paths.sh"
_mt_resolve_project_conf
# shellcheck disable=SC1090  # path comes from project.conf at runtime
[[ -n "$MT_PROJECT_CONF" ]] && source "$MT_PROJECT_CONF"

IMAGE_TAG=${IMAGE_TAG:-${CONTAINER_REGISTRY:-ghcr.io/YOUR_ORG}/mothertree-docs-mcp:latest}
PUSH=${PUSH:-false}
PLATFORMS=${PLATFORMS:-linux/amd64}

SRC="$REPO_ROOT/apps/docs-mcp"

echo "Building ${IMAGE_TAG} (platforms=${PLATFORMS}, push=${PUSH})"

# Use `docker build` (not `docker buildx build --push`): a docker-container
# buildx driver pushes the image straight out of the builder cache and never
# loads it into the local daemon, so the caller's `docker tag ... :latest` in
# ci/scripts/build-image.sh fails with "No such image".
if [[ "${PLATFORMS}" == *,* ]]; then
  echo "ERROR: PLATFORMS must be a single platform (got '${PLATFORMS}')" >&2
  exit 1
fi

docker build --platform "${PLATFORMS}" -t "${IMAGE_TAG}" "${SRC}"

if [[ "${PUSH}" == "true" ]]; then
  docker push "${IMAGE_TAG}"
  echo "Pushed ${IMAGE_TAG}"
else
  echo "Built (local) ${IMAGE_TAG}"
  echo "Push with: IMAGE_TAG=${IMAGE_TAG} PUSH=true $0"
fi
