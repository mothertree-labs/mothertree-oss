# docs-mcp

Small MCP server exposing Mother Tree Docs (LaSuite Docs) documents as MCP tools
for Open WebUI. It runs in the tenant's Docs namespace and forwards the caller's
Open WebUI/Keycloak access token unchanged to Docs' existing OIDC
resource-server API (`/external_api/v1.0`).

Tools:

- `search_documents(query, limit=10, parent_id=None)` — title/keyword search
  over documents visible to the signed-in user.
- `read_document(document_id, content_format="markdown", max_chars=...)` — read
  a document body converted from Yjs to markdown/html/json.

Auth flow:

```
Open WebUI (auth_type=system_oauth)
  -> docs-mcp (MCP_ALLOWED_HOSTS / no credentials held)
  -> Docs backend /external_api/v1.0 (Authorization: Bearer <user token>)
  -> Docs introspects as docs-app and enforces document permissions
```

Docs config required (`docs/docs-config.yaml.tpl`):

- `OIDC_RESOURCE_SERVER_ENABLED=True`
- `OIDC_OP_URL` (Keycloak issuer), `OIDC_OP_INTROSPECTION_ENDPOINT` (internal)
- `OIDC_RS_CLIENT_ID=docs-app`, `OIDC_RS_CLIENT_SECRET` (same `docs-app` secret)
- `OIDC_RS_AUDIENCE_CLAIM=client_id`, `OIDC_RS_ALLOWED_AUDIENCES=open-webui`
- `EXTERNAL_API` allowlist including `search` and `formatted_content`

Keycloak: `deploy-llm-webui.sh` adds an audience mapper to the `open-webui`
client so its access tokens carry audience `docs-app`, which Keycloak 26.8
requires for `docs-app` to introspect them.

Environment:

- `DOCS_API_URL` (default `http://backend:8000`)
- `DOCS_PUBLIC_URL` (optional, for document links)
- `DOCS_MCP_MAX_CHARS` (default `20000`)
- `MCP_HOST` / `MCP_PORT` / `MCP_PATH`
- `MCP_ALLOWED_HOSTS` (comma-separated Host headers accepted by the transport guard)

Build locally in a devbox with `scripts/devbox build docs-mcp`, then deploy with
`scripts/devbox deploy docs`.

This is intentionally minimal; the migration path is upstream's
`suitenumerique/docs` MCP server (`core/mcp_api` + docs-mcp, PR #2646), which
replaces this service with scoped OAuth permissions when it lands in a release.
