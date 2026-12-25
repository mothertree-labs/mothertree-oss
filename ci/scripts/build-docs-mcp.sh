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

if [[ "${PUSH}" == "true" ]]; then
  docker buildx build --platform "${PLATFORMS}" -t "${IMAGE_TAG}" --push "${SRC}"
  echo "Pushed ${IMAGE_TAG}"
else
  # --load supports a single platform only; PLATFORMS is native arch on devbox.
  if [[ "${PLATFORMS}" == *,* ]]; then
    echo "ERROR: PLATFORMS must be a single platform when PUSH=false (got '${PLATFORMS}')" >&2
    exit 1
  fi
  docker buildx build --platform "${PLATFORMS}" -t "${IMAGE_TAG}" --load "${SRC}"
  echo "Built (local) ${IMAGE_TAG}"
fi
