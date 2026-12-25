#!/usr/bin/env bash
# Install the Chromium build that the current directory's Playwright pins, with
# a time limit. Run it from the npm project (e2e/) after `npm ci`.
#
# Why the limit: Playwright 1.58 on Node 26 downloaded the browser and then hung
# while unpacking it (microsoft/playwright#40724), so every pipeline sat until
# Woodpecker's 90-minute limit, holding the shared cache's lock. An install
# takes well under a minute; one that waits for another pipeline's takes two.
set -euo pipefail

limit="${PLAYWRIGHT_INSTALL_TIMEOUT:-300}"

if ! command -v timeout >/dev/null 2>&1; then
  if [ "${CI:-}" = "true" ]; then
    echo "ERROR: 'timeout' (coreutils) is required in CI" >&2
    exit 1
  fi
  # Stock macOS has no timeout(1); a developer can press Ctrl-C.
  exec npx playwright install chromium
fi

rc=0
timeout --kill-after=10 "${limit}" npx playwright install chromium || rc=$?
if [ "${rc}" -eq 124 ] || [ "${rc}" -eq 137 ]; then
  echo "ERROR: 'playwright install chromium' did not finish within ${limit}s (node $(node --version))" >&2
fi
exit "${rc}"
