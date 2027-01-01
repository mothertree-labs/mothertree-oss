#!/usr/bin/env python3
"""Small docs-mcp server: exposes LaSuite Docs documents as MCP tools.

Runs next to the Docs backend in the docs namespace and forwards the caller's
Open WebUI/Keycloak access token unchanged to Docs' existing OIDC resource-server
API (/external_api/v1.0). Docs introspects the token and enforces document
permissions, so this service holds no credentials of its own.

Tools:
  search_documents(query, limit=10, parent_id=None)
  read_document(document_id, content_format="markdown", max_chars=...)

Environment:
  DOCS_API_URL          Base URL of the Docs backend (default http://backend:8000)
  DOCS_PUBLIC_URL       Optional Docs origin for links (e.g. https://docs.example.com)
  DOCS_MCP_MAX_CHARS    Maximum characters returned by read_document (default 20000)
  MCP_HOST              Bind address (default 0.0.0.0)
  MCP_PORT              Bind port (default 8765)
  MCP_PATH              Streamable HTTP path (default /mcp)
  MCP_ALLOWED_HOSTS     Comma-separated allowed Host headers for DNS-rebinding guard
"""

from __future__ import annotations

import json
import os
import uuid
from typing import Any

import httpx
from mcp.server.mcpserver import Context, MCPServer
from mcp.server.transport_security import TransportSecuritySettings

DOCS_API_URL = os.getenv("DOCS_API_URL", "http://backend:8000").rstrip("/")
DOCS_PUBLIC_URL = os.getenv("DOCS_PUBLIC_URL", "").rstrip("/")
MAX_CHARS_DEFAULT = int(os.getenv("DOCS_MCP_MAX_CHARS", "20000"))

MCP_HOST = os.getenv("MCP_HOST", "0.0.0.0")
MCP_PORT = int(os.getenv("MCP_PORT", "8765"))
MCP_PATH = os.getenv("MCP_PATH", "/mcp")
ALLOWED_HOSTS = [h.strip() for h in os.getenv("MCP_ALLOWED_HOSTS", "").split(",") if h.strip()]
if not ALLOWED_HOSTS:
    ALLOWED_HOSTS = [f"localhost:{MCP_PORT}", f"127.0.0.1:{MCP_PORT}"]

mcp = MCPServer(
    name="mothertree-docs",
    instructions=(
        "Search and read documents in this tenant's Mother Tree Docs instance. "
        "Tools act as the signed-in user: results only include documents that user can access."
    ),
)


def _bearer_token(ctx: Context) -> str:
    """Return the caller's bearer token from the MCP HTTP request headers."""
    headers = ctx.headers or {}
    authorization = headers.get("authorization") or ""
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token.strip():
        raise ValueError(
            "Missing bearer token. Enable the Docs connector in Open WebUI while signed in "
            "through Keycloak, then try again."
        )
    return token.strip()


def _document_url(document_id: str) -> str | None:
    """Public link to the document, when DOCS_PUBLIC_URL is configured."""
    if not DOCS_PUBLIC_URL:
        return None
    return f"{DOCS_PUBLIC_URL}/docs/{document_id}/"


def _docs_error(response: httpx.Response) -> str:
    """Translate a Docs HTTP error into a short, non-sensitive message."""
    detail = ""
    try:
        payload = response.json()
        if isinstance(payload, dict):
            detail = str(payload.get("detail") or payload.get("error") or "")
    except ValueError:
        pass
    if response.status_code == 401:
        return "Docs rejected the authentication token (401). Sign out and back in to Open WebUI, then retry."
    if response.status_code == 403:
        return "Docs denied access to this resource (403)." + (f" {detail}" if detail else "")
    if response.status_code == 404:
        return "Document not found or not accessible to the signed-in user (404)."
    if response.status_code == 429:
        return "Docs rate-limited this request (429). Try again shortly."
    if response.status_code >= 500:
        return f"Docs is unavailable (HTTP {response.status_code})."
    return f"Docs API request failed (HTTP {response.status_code})." + (f" {detail}" if detail else "")


async def _docs_get(ctx: Context, path: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
    """GET a Docs external API resource as the signed-in user."""
    token = _bearer_token(ctx)
    url = f"{DOCS_API_URL}/external_api/v1.0{path}"
    try:
        async with httpx.AsyncClient(timeout=20.0) as client:
            response = await client.get(
                url,
                params=params,
                headers={
                    "Authorization": f"Bearer {token}",
                    "Accept": "application/json",
                    # The backend sets SECURE_SSL_REDIRECT=True and trusts this
                    # header (SECURE_PROXY_SSL_HEADER); without it Django 301s
                    # this cluster-internal HTTP call to HTTPS.
                    "X-Forwarded-Proto": "https",
                },
            )
    except httpx.HTTPError as exc:
        raise ValueError(f"Could not reach Docs API: {type(exc).__name__}") from exc
    if not response.is_success:
        raise ValueError(_docs_error(response))
    try:
        payload = response.json()
    except ValueError as exc:
        raise ValueError(
            f"Docs API returned a non-JSON response (HTTP {response.status_code})."
        ) from exc
    if not isinstance(payload, dict):
        raise ValueError("Docs API returned an unexpected response shape.")
    return payload


@mcp.tool()
async def search_documents(
    query: str,
    ctx: Context,
    limit: int = 10,
    parent_id: str | None = None,
) -> str:
    """Search Mother Tree Docs for documents visible to the signed-in user.

    The query matches document titles (Docs falls back to title search when no
    full-text indexer is configured). Use the returned ids with read_document to read
    the body. `parent_id`, when given, restricts the search to that document's
    subtree.

    Returns JSON: {"count": N, "results": [{"id", "title", "excerpt",
    "updated_at", "url"}]}.
    """
    query = query.strip()
    if not query:
        raise ValueError("query must not be empty.")
    limit = max(1, min(int(limit), 50))
    params: dict[str, Any] = {"q": query, "page_size": limit}
    if parent_id:
        try:
            params["document"] = str(uuid.UUID(parent_id))
        except ValueError as exc:
            raise ValueError("parent_id must be a document UUID.") from exc

    payload = await _docs_get(ctx, "/documents/search/", params=params)
    raw_results = payload.get("results") or []
    results = []
    for item in raw_results[:limit]:
        document_id = str(item.get("id", ""))
        entry: dict[str, Any] = {
            "id": document_id,
            "title": item.get("title") or "",
            "excerpt": item.get("excerpt") or "",
            "updated_at": item.get("updated_at"),
        }
        url = _document_url(document_id)
        if url:
            entry["url"] = url
        parent = item.get("parent")
        if isinstance(parent, dict) and parent.get("id"):
            entry["parent_id"] = str(parent["id"])
            entry["parent_title"] = parent.get("title") or ""
        results.append(entry)

    return json.dumps(
        {"count": payload.get("count", len(results)), "results": results},
        ensure_ascii=False,
    )


@mcp.tool()
async def read_document(
    document_id: str,
    ctx: Context,
    content_format: str = "markdown",
    max_chars: int | None = None,
) -> str:
    """Read a Mother Tree Docs document visible to the signed-in user.

    Returns its title and body as JSON, converted from the collaborative editor
    format to markdown (or html/json). `document_id` is the id returned by
    search_documents. Content longer than `max_chars` (default 20000) is
    truncated with a note.
    """
    try:
        parsed_id = str(uuid.UUID(document_id))
    except ValueError as exc:
        raise ValueError("document_id must be a document UUID (from search_documents).") from exc
    content_format = content_format.lower()
    if content_format not in {"markdown", "html", "json"}:
        raise ValueError("content_format must be one of: markdown, html, json.")
    limit = MAX_CHARS_DEFAULT
    if max_chars is not None:
        limit = max(200, min(int(max_chars), MAX_CHARS_DEFAULT))

    payload = await _docs_get(
        ctx,
        f"/documents/{parsed_id}/formatted-content/",
        params={"content_format": content_format},
    )
    content = payload.get("content")
    truncated = False
    if isinstance(content, str) and len(content) > limit:
        content = content[:limit] + "\n\n[...content truncated by docs-mcp...]"
        truncated = True

    result: dict[str, Any] = {
        "id": str(payload.get("id") or parsed_id),
        "title": payload.get("title") or "",
        "content_format": content_format,
        "content": content if content is not None else "",
        "truncated": truncated,
        "created_at": payload.get("created_at"),
        "updated_at": payload.get("updated_at"),
    }
    url = _document_url(parsed_id)
    if url:
        result["url"] = url
    return json.dumps(result, ensure_ascii=False)


if __name__ == "__main__":
    security = TransportSecuritySettings(
        enable_dns_rebinding_protection=True,
        allowed_hosts=ALLOWED_HOSTS,
    )
    mcp.run(
        transport="streamable-http",
        host=MCP_HOST,
        port=MCP_PORT,
        streamable_http_path=MCP_PATH,
        transport_security=security,
    )
