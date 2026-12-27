#!/bin/bash

# Deploy the shared SearXNG metasearch engine into infra-llm.
#
# SearXNG powers Open WebUI's web search (WEB_SEARCH_ENGINE=searxng,
# SEARXNG_QUERY_URL=http://searxng.infra-llm.svc.cluster.local:8080/search).
# It is independent of the inference backend: it serves the keyless JSON API
# whether Open WebUI talks to the in-cluster Ollama or to an external
# OpenAI-compatible API (llm.external_url). See docs/plans/llm/web-search.md.
#
# Called by: deploy_infra (and deploy-llm.sh when it deploys Ollama too).
# Can also be run standalone.
#
# Usage:
#   ./apps/deploy-searxng.sh -e <env>
#
# Examples:
#   ./apps/deploy-searxng.sh -e dev
#   ./apps/deploy-searxng.sh -e prod

set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
source "${REPO_ROOT}/scripts/lib/common.sh"
source "${REPO_ROOT}/scripts/lib/args.sh"

mt_usage() {
  echo "Usage: $0 -e <env>"
  echo ""
  echo "Deploy the shared SearXNG metasearch engine to the infra-llm namespace."
  echo ""
  echo "Options:"
  echo "  -e <env>       Environment (e.g., dev, prod)"
  echo "  -h, --help     Show this help"
}

mt_parse_args "$@"
mt_require_env

# Full infra-config load sets KUBECONFIG/NS_* (same preamble as deploy-llm.sh).
source "${REPO_ROOT}/scripts/lib/infra-config.sh"
mt_load_infra_config

MANIFESTS_DIR="$REPO_ROOT/apps/manifests/llm"
mt_require_commands kubectl yq envsubst

print_status "Applying namespace..."
kubectl apply -f "${MANIFESTS_DIR}/namespace.yaml"

# ---------------------------------------------------------------------------
# SearXNG metasearch engine — shared infra-llm service powering Open WebUI web
# search (the alternative-provider route from docs/plans/llm/web-search.md:
# self-hosted metasearch, no external API key). Keyless JSON API consumed by
# Open WebUI tenants via SEARXNG_QUERY_URL.
# ---------------------------------------------------------------------------
print_status "Deploying SearXNG metasearch engine..."
mt_reset_change_tracker

# Stable cookie-signing key across deploys: reuse the existing secret's key
# when present, otherwise generate one (read-or-generate, same pattern as the
# repo's password helpers). The key only signs the SearXNG UI's own cookies —
# the Open WebUI JSON API is keyless — but it MUST differ from the image
# default "ultrasecretkey", which SearXNG refuses to start with.
SEARXNG_SECRET_KEY="$(kubectl get secret searxng-settings -n infra-llm -o yaml 2>/dev/null \
  | yq '.data["settings.yml"] // ""' 2>/dev/null \
  | base64 -d 2>/dev/null \
  | sed -n 's/^[[:space:]]*secret_key:[[:space:]]*"\([^"]*\)".*/\1/p' || true)"
if [ -z "$SEARXNG_SECRET_KEY" ]; then
  print_status "No existing SearXNG secret key found — generating one"
  SEARXNG_SECRET_KEY="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
fi
export SEARXNG_SECRET_KEY

# The settings Secret is applied OUTSIDE mt_apply: kubectl client-side apply
# always reports "configured" for a stringData Secret (stored as data but
# annotated as stringData), which would otherwise force a restart on every
# deploy. Real settings changes are detected by diffing the settings.yml
# content before/after the apply instead.
_mt_searxng_prev="$(kubectl get secret searxng-settings -n infra-llm -o yaml 2>/dev/null \
  | yq '.data["settings.yml"] // ""' 2>/dev/null | base64 -d 2>/dev/null || true)"

kubectl apply -f <(envsubst '${SEARXNG_SECRET_KEY}' < "${MANIFESTS_DIR}/searxng-settings.yaml.tpl")

_mt_searxng_cur="$(kubectl get secret searxng-settings -n infra-llm -o yaml 2>/dev/null \
  | yq '.data["settings.yml"] // ""' 2>/dev/null | base64 -d 2>/dev/null || true)"
if [ "${_mt_searxng_prev}" != "${_mt_searxng_cur}" ]; then
  print_status "SearXNG settings changed — restart will be triggered"
  _mt_deploy_changed=true
fi

# Deployment + Service go through the change tracker normally.
mt_apply kubectl apply -f <(envsubst '${SEARXNG_SECRET_KEY}' < "${MANIFESTS_DIR}/searxng.yaml.tpl")

# Restart on config change (e.g. the settings secret changing) so the new
# settings are actually picked up — same conditional-restart pattern as Ollama.
mt_restart_if_changed deployment/searxng -n infra-llm

print_status "Waiting for SearXNG to be ready..."
kubectl rollout status deployment/searxng -n infra-llm --timeout=180s || {
  print_warning "SearXNG rollout not ready within timeout — dumping pod diagnostics"
  dump_pod_diagnostics infra-llm "app=searxng"
}

print_status "Verifying SearXNG health endpoint..."
kubectl run -n infra-llm --rm -i --restart=Never searxng-health-check \
  --image=curlimages/curl:8.12.1 \
  -- curl -sf http://searxng.infra-llm.svc.cluster.local:8080/healthz >/dev/null 2>&1 \
  && print_success "SearXNG health endpoint OK" \
  || print_warning "SearXNG health check failed — check pod logs"

print_success "SearXNG metasearch engine deployed!"
print_success "  API:  http://searxng.infra-llm.svc.cluster.local:8080/search?format=json"
