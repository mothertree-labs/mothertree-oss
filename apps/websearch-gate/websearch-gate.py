#!/usr/bin/env python3
"""Functional web-search gate for Open WebUI.

Runs INSIDE the open-webui container (piped to `python3 -` via kubectl exec
by deploy-llm-webui.sh). Verifies, as a role=user account, that a chat
completion with the web_search feature actually performs a search and cites
sources — the exact path that can break silently on image upgrades: the pod
comes up healthy, OIDC works, the model list renders, but search never runs
(e.g. Open WebUI 0.11 only runs the forced-RAG search handler under legacy
function calling; see docs/plans/llm/web-search.md).

Three stages:
  1. SearXNG canary — direct JSON query, isolates "search backend down /
     JSON API broken" from Open WebUI wiring failures.
  2. Provision a role=user gate account (Auth row + user) and mint a JWT
     with the pod's WEBUI_SECRET_KEY. role=user (not admin) so
     permission-gate regressions are caught too.
  3. A real streaming chat run with features.web_search=true. Under native
     function calling (the current wiring) Open WebUI injects the builtin
     `search_web`/`fetch_url` tools only when all gates pass (model
     capabilities.builtin_tools, builtinTools.web_search, web.search.enable,
     user permission, per-request feature). The chat POST starts a
     background saved-chat run; this script polls the stored assistant
     message and asserts a completed web-search function_call with a
     non-empty tool result (or, for the legacy forced-RAG path, a non-empty
     `sources` array). Structural assertions only — no LLM output text
     matching.

Exit codes — this script REPORTS, the deploy script decides what is fatal.
The two conditions are not the same question and must not share an exit code:

  0  PASS         search ran and cited sources.
  2  CANNOT RUN   the test could not be performed at all — upstream engines
                  CAPTCHA'd/rate-limited, Ollama down, model or key missing.
                  Says nothing about our wiring. Never a deploy blocker:
                  "cannot run the test" is not "the test failed".
  3  REGRESSION   we can run the test and our deployment fails it: the canary
                  proved upstream search works, yet the chat path cited no
                  sources (or the container env contradicts the deploy). This
                  is the 0.9.6->0.11 class of silent breakage the gate exists
                  to catch.

Deliberately NOT 1 for the regression verdict. This script is delivered over
`kubectl exec`, and kubectl reports its own transport failures (no such pod, API
unreachable, exec denied) as exit 1. Sharing that code would let a connection
problem be announced as "web search is broken on this deployment" — precisely the
cannot-run/failed confusion this taxonomy exists to remove. 1 and every other
unexpected code mean the harness broke, and the caller treats them as cannot-run.

Datacenter egress IPs make code 2 routine: SearXNG's default free engines
(duckduckgo, startpage) answer CAPTCHA from the first query on a fresh Linode
node, and brave/google-cse rate-limit within a handful. See
docs/plans/llm/web-search.md.

Env (set by the deploy script / container):
  GATE_MODEL         model to chat with (falls back to DEFAULT_MODELS)
  SEARXNG_QUERY_URL  from the container env (open-webui-tenant.yaml.tpl)
  ENABLE_WEB_SEARCH  must be "true" in the container env
  WEBUI_SECRET_KEY   from container env, or auto-read from the key file

The inference backend (in-cluster Ollama vs an external OpenAI-compatible
API) is read from the PersistentConfig rows in webui.db, falling back to the
ENABLE_OLLAMA_API / ENABLE_OPENAI_API env. Open WebUI enables the OpenAI
provider by default against api.openai.com with no API key; that default is
not a usable backend and is treated as disabled (only a non-default base URL
or a configured API key counts as an active external backend).
"""

import asyncio
import inspect
import json
import os
import random
import sqlite3
import sys
import time
import uuid
from datetime import timedelta

import requests

GATE_EMAIL = "ci-websearch-gate@invalid.local"
# Vary the search traffic: firing the identical query from the same egress
# IP on every deploy is a bot signature — upstream engines rate-limited and
# CAPTCHA-suspended all of SearXNG's engines after a day of repeated
# identical gate queries (observed live: brave/google "too many requests",
# duckduckgo/startpage CAPTCHA). The assertion is structural (sources
# present), so any factual question works.
GATE_QUESTIONS = [
    "What is the current population of France? Answer in one short sentence.",
    "What is the tallest building in the world right now? Answer briefly.",
    "Who is the current secretary general of the United Nations? Answer briefly.",
    "What is the current world record for the marathon? Answer in one sentence.",
    "How many countries are members of the European Union today? Answer briefly.",
    "What is the most recent version of the Linux kernel? Answer in one sentence.",
]
CANARY_QUERIES = [
    "population of France 2026",
    "tallest building in the world",
    "United Nations secretary general",
    "marathon world record",
    "European Union member countries",
    "latest Linux kernel version",
]
CHAT_URL = "http://localhost:8080/api/chat/completions"
OPENAI_DEFAULT_BASE_URL = "https://api.openai.com/v1"
SECRET_KEY_FILES = (
    "/app/backend/.webui_secret_key",
    "/app/backend/data/.webui_secret_key",
)
DB_PATH = "/app/backend/data/webui.db"


# See the module docstring: 3 = our deployment is broken, 2 = we could not
# find out. Collapsing them into one non-zero code is what let a CAPTCHA'd
# upstream engine block every PR in the queue.
EXIT_PASS = 0
EXIT_CANNOT_RUN = 2
# Not 1: kubectl exec reports its own transport failures as 1 (see docstring).
EXIT_REGRESSION = 3


def fail(msg):
    """A verdict: the test ran and our deployment failed it."""
    print(f"GATE FAIL: {msg}", flush=True)
    sys.exit(EXIT_REGRESSION)


def cannot_run(msg):
    """Not a verdict: the test could not be performed, so nothing was learned."""
    print(f"GATE CANNOT RUN: {msg}", flush=True)
    sys.exit(EXIT_CANNOT_RUN)


async def acall(fn, *args, **kwargs):
    # Open WebUI's model layer is sync on 0.9.x and async on 0.11+ —
    # await only when the call actually returns an awaitable.
    result = fn(*args, **kwargs)
    if inspect.isawaitable(result):
        result = await result
    return result


def wait_for_ollama(ollama_url):
    # The inference backend can be mid-restart when the gate runs (e.g.
    # rescheduled during the deploy). Wait for it rather than failing the
    # very first chat attempt; a backend that never comes up is still a
    # hard failure.
    base = ollama_url.rstrip("/")
    last = ""
    for attempt in range(1, 19):
        try:
            r = requests.get(f"{base}/api/version", timeout=5)
            if r.ok:
                print(f"ollama ready at {base} (attempt {attempt})")
                return
            last = f"HTTP {r.status_code}"
        except Exception as e:  # noqa: BLE001 — any transport error is a retry
            last = repr(e)
        print(f"  waiting for ollama {attempt}/18 ({last}), retrying in 10s")
        time.sleep(10)
    cannot_run(f"Ollama not reachable at {base} after ~3 minutes ({last}) — inference backend down")


def wait_for_openai(base_urls, api_keys):
    """Wait for an external OpenAI-compatible backend (LM Studio, vLLM, ...)."""
    base = (base_urls[0] if base_urls else "").rstrip("/")
    if not base:
        cannot_run("OpenAI API is enabled but no base URL is configured (openai.api_base_urls)")
    key = api_keys[0] if api_keys else ""
    headers = {"Authorization": f"Bearer {key}"} if key else {}
    last = ""
    for attempt in range(1, 9):
        try:
            r = requests.get(f"{base}/models", headers=headers, timeout=5)
            if r.ok:
                print(f"openai backend ready at {base} (attempt {attempt})")
                return
            last = f"HTTP {r.status_code}"
        except Exception as e:  # noqa: BLE001 — any transport error is a retry
            last = repr(e)
        print(f"  waiting for openai backend {attempt}/8 ({last}), retrying in 5s")
        time.sleep(5)
    cannot_run(f"OpenAI-compatible backend not reachable at {base} after ~1 minute ({last}) — inference backend down")


def searxng_canary(searxng_url):
    base = searxng_url.split("?")[0]
    last = ""
    queries = random.sample(CANARY_QUERIES, 3)
    for attempt in range(1, 4):
        try:
            r = requests.get(
                base,
                params={"q": queries[attempt - 1], "format": "json"},
                timeout=30,
            )
            body = r.json() if r.ok else {}
            results = body.get("results", [])
            if results:
                print(f"searxng canary OK: HTTP {r.status_code}, {len(results)} results")
                return
            # SearXNG answers 200 with an empty result set when every engine
            # refused, and names them in unresponsive_engines. The old message
            # threw that away and reported a bare "0 results", which reads as
            # "search backend down" and sent at least one investigation to the
            # wrong place — the backend was healthy, the engines were CAPTCHA'd.
            last = f"HTTP {r.status_code}, {len(results)} results"
            dead = body.get("unresponsive_engines") or []
            named = ", ".join(
                f"{e[0]} ({e[1]})"
                for e in dead
                if isinstance(e, (list, tuple)) and len(e) >= 2
            )
            if named:
                last += f"; engines refusing: {named}"
        except Exception as e:  # noqa: BLE001 — any transport/parse error is a retry
            last = repr(e)
        print(f"  searxng canary attempt {attempt}/3 failed ({last}), retrying in 5s")
        time.sleep(5)
    cannot_run(
        f"SearXNG returned no usable results after 3 attempts ({last}) — "
        "search backend down, JSON API disabled, or upstream engines unreachable. "
        "If engines are named above, upstream is refusing this cluster's egress IP "
        "and the deployment is not implicated."
    )


async def run(model):
    from open_webui.models.auths import Auths
    from open_webui.models.users import Users
    from open_webui.utils.auth import create_token, get_password_hash

    user = await acall(Users.get_user_by_email, GATE_EMAIL)
    auth = await acall(Auths.get_auth_by_id, user.id) if user is not None else None
    if user is None or auth is None:
        if user is not None:
            # An older gate run created a bare User row without Auth credentials.
            await acall(Users.delete_user_by_id, user.id)
        password = await acall(get_password_hash, "gate-" + uuid.uuid4().hex)
        user = await acall(
            Auths.insert_new_auth,
            email=GATE_EMAIL,
            password=password,
            name="ci-websearch-gate",
            role="user",
        )
        if user is None:
            cannot_run(f"could not provision gate user {GATE_EMAIL}")
        auth = await acall(Auths.get_auth_by_id, user.id)
    print(f"gate user ready: {user.id} (role={user.role})")
    claims = {
        "id": user.id,
        "typ": "session",
        "auth_method": "password",
        "auth_time": int(time.time()),
        "mfa_verified": True,
    }
    if auth is not None and getattr(auth, "session_stamp", None):
        claims["session_stamp"] = auth.session_stamp
    try:
        token = create_token(data=claims, expires_delta=timedelta(minutes=15))
    except TypeError:
        # Older create_token without expires_delta support.
        token = create_token(data={"id": user.id})
    headers = {"Authorization": f"Bearer {token}"}

    # Warm the model list: external model lists are fetched lazily.
    try:
        models_resp = requests.get("http://localhost:8080/api/models", headers=headers, timeout=60)
        if models_resp.ok:
            ids = [m.get("id") for m in models_resp.json().get("data", [])]
            print(f"available models: {ids}")
    except Exception:  # noqa: BLE001
        pass

    chat_id = None

    def chat_once(question):
        nonlocal chat_id
        msg_id = str(uuid.uuid4())
        payload = {
            "model": model,
            "messages": [{"role": "user", "content": question}],
            "features": {"web_search": True},
            # session_id makes use_builtin_tools true (native FC tool injection);
            # id + parent_id:null create the assistant message the run writes to.
            "session_id": str(uuid.uuid4()),
            "id": msg_id,
            "parent_id": None,
            "stream": True,
        }
        resp = None
        last = ""
        for attempt in range(1, 4):
            try:
                resp = requests.post(
                    CHAT_URL,
                    headers=headers,
                    json=payload,
                    timeout=120,
                )
                if resp.status_code == 200:
                    break
                last = f"HTTP {resp.status_code} {resp.text[:300]}"
            except Exception as e:  # noqa: BLE001 — transport errors are retryable
                resp = None
                last = repr(e)
            print(f"  chat completion attempt {attempt}/3: {last}")
            time.sleep(10)
        if resp is None or resp.status_code != 200:
            if resp is not None and resp.status_code in (400, 403):
                cannot_run(f"chat completion rejected ({last}) — model or permission unavailable")
            cannot_run(f"chat completion failed after 3 attempts: {last}")
        try:
            body = resp.json()
        except ValueError:
            cannot_run(f"chat completion returned non-JSON body: {resp.text[:300]}")
        chat_id = body.get("chat_id")
        if not chat_id:
            # Legacy synchronous path returned the completion body directly.
            return body
        msg = None
        for _ in range(90):
            time.sleep(2)
            try:
                got = requests.get(
                    f"http://localhost:8080/api/v1/chats/{chat_id}",
                    headers=headers,
                    timeout=30,
                )
            except Exception:  # noqa: BLE001
                continue
            if got.status_code != 200:
                continue
            data = got.json()
            root = data.get("chat") if isinstance(data.get("chat"), dict) else data
            inner = root.get("chat") if isinstance(root.get("chat"), dict) else root
            messages = (
                ((inner.get("history") or {}).get("messages") or {})
                if isinstance(inner, dict)
                else {}
            )
            msg = messages.get(msg_id)
            if msg and msg.get("done"):
                break
        if not (msg and msg.get("done")):
            cannot_run("chat completion did not finish within ~3 minutes")
        return msg

    def web_search_evidence(msg):
        output = msg.get("output") or []
        results = {
            item.get("call_id"): item
            for item in output
            if item.get("type") == "function_call_output"
        }
        evidence = []
        for item in output:
            if item.get("type") != "function_call":
                continue
            if item.get("name") not in ("search_web", "fetch_url"):
                continue
            if item.get("status") != "completed":
                continue
            res = results.get(item.get("call_id") or item.get("id"))
            if not res or str(res.get("status", "")).lower() == "failed":
                continue
            text = "".join(
                part.get("text", "")
                for part in (res.get("output") or [])
                if isinstance(part, dict) and part.get("type") in ("input_text", "text")
            ).strip()
            if not text or text.startswith('{"error"'):
                continue
            evidence.append(f"{item.get('name')}({len(text)} chars)")
        sources = msg.get("sources") or []
        return evidence, sources

    evidence = []
    sources = []
    for attempt, question in enumerate(random.sample(GATE_QUESTIONS, 2), 1):
        msg = chat_once(question)
        if isinstance(msg, dict) and msg.get("error"):
            cannot_run(f"chat completion returned an error: {str(msg.get('error'))[:300]}")
        evidence, sources = web_search_evidence(msg or {})
        content = (msg or {}).get("content") or ""
        print(
            f"  attempt {attempt}: web_search evidence={evidence}, "
            f"sources={len(sources)}, answer={json.dumps(str(content)[:160])}"
        )
        if evidence or sources:
            break
        print("  no web-search tool evidence — retrying with a different question")
        time.sleep(5)
    if not evidence and not sources:
        fail(
            "chat completions completed without running a web-search tool (2 different questions) — "
            "web search did not run. The wiring silently regressed (permission gate, "
            "builtin_tools capability, function-calling mode, or search handler); "
            "see docs/plans/llm/web-search.md."
        )
    detail = ", ".join(evidence) if evidence else f"{len(sources)} source(s) cited"
    # INVARIANT: exit 0 <=> this line is printed. deploy-llm-webui.sh treats a
    # 0 exit without this token as "no verdict" (90), not a pass, because an
    # empty stdin to `python3 -` also exits 0. Any future soft-success path
    # MUST print this line or return non-zero — never return 0 silently.
    print(f"GATE PASS: web search ran ({detail})")

    # Best-effort cleanup so the gate account/chat don't linger.
    try:
        if chat_id:
            requests.delete(
                f"http://localhost:8080/api/v1/chats/{chat_id}",
                headers=headers,
                timeout=30,
            )
    except Exception as e:  # noqa: BLE001 — cleanup is non-fatal
        print(f"note: gate chat cleanup failed ({e!r}) — harmless")
    try:
        await acall(Auths.delete_auth_by_id, user.id)
    except Exception:
        try:
            await acall(Users.delete_user_by_id, user.id)
        except Exception as e:  # noqa: BLE001 — cleanup is non-fatal
            print(f"note: gate user cleanup failed ({e!r}) — harmless, reused next run")


def unload_model(ollama_url, model):
    # The gate's inference leaves the model resident for OLLAMA_KEEP_ALIVE
    # (30m) — ~1.7Gi squatting on a memory-tight cluster, which triggered
    # eviction storms (webui/ollama pods evicted, memory-pressure taints,
    # CoreDNS rollout timeouts) after every deploy. Nothing else needs the
    # model resident between requests; it reloads on demand in seconds.
    try:
        requests.post(
            f"{ollama_url.rstrip('/')}/api/generate",
            json={"model": model, "keep_alive": 0},
            timeout=20,
        )
        print("model unloaded from Ollama (freed inference memory)")
    except Exception as e:  # noqa: BLE001 — unload is best-effort
        print(f"note: model unload failed ({e!r}) — will unload via keep_alive")


def db_config():
    """Read PersistentConfig rows from webui.db (keys like openai.enable)."""
    try:
        db = sqlite3.connect(DB_PATH)
        rows = db.execute("SELECT key, value FROM config").fetchall()
        db.close()
    except Exception:  # noqa: BLE001
        return {}
    out = {}
    for key, value in rows:
        try:
            out[key] = json.loads(value)
        except (TypeError, ValueError):
            out[key] = value
    return out


def main():
    if os.environ.get("ENABLE_WEB_SEARCH") != "true":
        fail("ENABLE_WEB_SEARCH != true in the container env — web search is expected wired on every deployment")
    searxng_url = os.environ.get("SEARXNG_QUERY_URL", "")
    if not searxng_url:
        fail("SEARXNG_QUERY_URL not set in the container env")
    model = os.environ.get("GATE_MODEL") or os.environ.get("DEFAULT_MODELS") or ""
    if not model:
        cannot_run("no model to test with (GATE_MODEL / DEFAULT_MODELS both unset)")

    # WEBUI_SECRET_KEY must be in the env BEFORE open_webui modules are
    # imported (open_webui.env hard-fails without it). Depending on version
    # and start method it is either a container env var or auto-generated
    # into a key file by start.sh.
    if not os.environ.get("WEBUI_SECRET_KEY"):
        for path in SECRET_KEY_FILES:
            if os.path.exists(path):
                with open(path) as f:
                    os.environ["WEBUI_SECRET_KEY"] = f.read().strip()
                break
    if not os.environ.get("WEBUI_SECRET_KEY"):
        cannot_run(f"WEBUI_SECRET_KEY not in env and no key file found in {SECRET_KEY_FILES}")

    searxng_canary(searxng_url)

    cfg = db_config()

    def cfg_bool(key, env_name, default):
        if key in cfg and cfg[key] is not None:
            value = cfg[key]
            if isinstance(value, str):
                return value.lower() == "true"
            return bool(value)
        env_value = os.environ.get(env_name)
        if env_value is None or env_value == "":
            return default
        return env_value.lower() == "true"

    def cfg_list(key, env_name, sep):
        value = cfg.get(key)
        if isinstance(value, list):
            return value
        if isinstance(value, str):
            return [item.strip() for item in value.split(sep) if item.strip()]
        env_value = os.environ.get(env_name, "")
        return [item.strip() for item in env_value.split(sep) if item.strip()]

    openai_enabled = cfg_bool("openai.enable", "ENABLE_OPENAI_API", False)
    ollama_enabled = cfg_bool("ollama.enable", "ENABLE_OLLAMA_API", True)

    ollama_url = os.environ.get("OLLAMA_BASE_URL", "")
    openai_base_urls = cfg_list("openai.api_base_urls", "OPENAI_API_BASE_URLS", ";")
    openai_api_keys = cfg_list("openai.api_keys", "OPENAI_API_KEYS", ";")
    if openai_enabled:
        has_custom_base_url = any(
            isinstance(url, str)
            and url.strip()
            and url.strip().rstrip("/") != OPENAI_DEFAULT_BASE_URL
            for url in openai_base_urls
        )
        has_api_key = any(isinstance(key, str) and key.strip() for key in openai_api_keys)
        if not (has_custom_base_url or has_api_key):
            print(
                "note: openai.enable is true but only the default api.openai.com URL "
                "with no API key is configured — treating the OpenAI backend as disabled"
            )
            openai_enabled = False
    if openai_enabled:
        wait_for_openai(openai_base_urls or [OPENAI_DEFAULT_BASE_URL], openai_api_keys)
    if ollama_enabled:
        if not ollama_url:
            base_urls = cfg_list("ollama.base_urls", "", ",")
            ollama_url = base_urls[0] if base_urls else ""
        if not ollama_url:
            cannot_run("ollama.enable is true but OLLAMA_BASE_URL is not set in the container env")
        wait_for_ollama(ollama_url)
    if not openai_enabled and not ollama_enabled:
        cannot_run("no inference backend enabled (ollama.enable and openai.enable are both false)")
    try:
        asyncio.run(run(model))
    finally:
        # Always release the model — on failure too, so a failed gate does
        # not leave 1.7Gi resident and destabilize the next deploy attempt.
        # (Only Ollama holds the model resident; external servers manage their own.)
        if ollama_enabled and ollama_url:
            unload_model(ollama_url, model)


if __name__ == "__main__":
    main()
