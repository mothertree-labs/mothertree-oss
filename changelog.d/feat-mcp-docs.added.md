- **Docs MCP connector for Open WebUI.** A minimal in-cluster `docs-mcp`
  service exposes `search_documents` and `read_document` tools, forwarding the
  signed-in user's Keycloak token to Docs' OIDC resource-server API so normal
  document permissions apply. Docs now enables its resource server for the
  `open-webui` client (with a Keycloak audience mapper), the devbox builds
  `docs-mcp` locally, and y-provider trusts the devbox local CA for backend
  JWKS verification. Both the `docs-mcp` service and Docs' OIDC resource-server
  settings are deployed only for tenants with `features.llm_enabled`.
- **Devbox Open WebUI keeps its data on a PVC** (2 Gi) instead of an emptyDir,
  so restarts no longer re-download the ~900 MB embedding model from
  HuggingFace or reset the database. Added a startup probe for the first-start
  model download and a tool-call iteration cap so models cannot loop forever.
- **Local devbox MCP server is started with Open WebUI.** When
  `.devbox/mcp/ctl.sh` and `connection.json` exist, `scripts/devbox up` and
  `deploy llm-webui` start it, stop it on `down`/`nuke`, and pass its
  connections to `deploy-llm-webui.sh` so Open WebUI registers them alongside
  `docs-mcp` and selects them by default.
