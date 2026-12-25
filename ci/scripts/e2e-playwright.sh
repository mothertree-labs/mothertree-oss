#!/usr/bin/env bash
set -euo pipefail

echo "--- :playwright: E2E Browser Tests"

# Resolve tenant from Valkey lease (sets E2E_BASE_DOMAIN, E2E_TENANT, etc.)
if [[ "${CI:-}" == "true" ]]; then
  source ci/scripts/ci-resolve-tenant.sh
  # Persist the resolved tenant so the on-failure diagnostics step
  # (ci/scripts/ci-e2e-diagnostics.sh, a `when: status: [failure]` sibling step
  # in e2e-shard-5/10) can locate the tenant namespaces even if the Valkey lease
  # has since expired during a long shard. Workspace is shared across a
  # workflow's steps, so the file is readable there. Best-effort.
  if [[ -n "${E2E_TENANT:-}" ]]; then
    printf '%s\n' "$E2E_TENANT" > .e2e-tenant 2>/dev/null || true
  fi
  # Acquire e2e protection lock — blocks deploy_infra on other pipelines
  # from running while our tests are active.
  ci/scripts/ci-e2e-lock.sh acquire
fi

# Requires E2E_BASE_DOMAIN and E2E_TENANT to be set in the CI environment.
# These are non-secret config values pointing to the dev environment.
if [[ -z "${E2E_BASE_DOMAIN:-}" || -z "${E2E_TENANT:-}" ]]; then
  echo "Skipping: E2E_BASE_DOMAIN and E2E_TENANT must be set"
  exit 0
fi

# Use the shared browser cache populated by the e2e-setup pipeline.
# If browsers are already present, playwright install is a no-op.
export PLAYWRIGHT_BROWSERS_PATH=/tmp/playwright-browsers

cd e2e
npm ci --ignore-scripts
# System deps (libnss3, libatk, etc.) are pre-installed by Ansible.
# Only download the Chromium browser binary if not already cached.
../ci/scripts/playwright-install-chromium.sh

SHARD_ARG=""
if [[ -n "${E2E_SHARD:-}" ]]; then
  SHARD_ARG="--shard=${E2E_SHARD}"
  echo "Running shard ${E2E_SHARD}"
fi

npx playwright test --project=ci ${SHARD_ARG}
