- **Open WebUI web search works under native function calling and with
  external/host LLM backends.** SearXNG is now deployed independently of
  Ollama, the web-search settings are upserted into `webui.db` (fixing the
  bogus `web_search.enable` key), and only the `search_web`/`fetch_url` builtin
  tools are enabled. The web-search gate handles Open WebUI 0.14 auth and
  streaming runs and external OpenAI-compatible backends.
- **Open WebUI no longer enables its default OpenAI provider against
  `api.openai.com`** for Ollama-backed deployments. The default provider row is
  disabled in the config DB unless a custom OpenAI-compatible backend is
  configured, and the web-search gate ignores the unusable default instead of
  polling `api.openai.com` and reporting `GATE CANNOT RUN`.
- **Open WebUI reloads `webui.db` config changes deterministically.** Deploy
  upserts for function calling, MCP connectors/default metadata and web-search
  settings now restart the pod only when a row actually changed, instead of
  writing behind the running process.
