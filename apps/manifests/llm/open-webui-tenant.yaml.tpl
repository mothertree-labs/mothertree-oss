---
apiVersion: v1
kind: Secret
metadata:
  name: open-webui-oidc
  namespace: ${NS_LLM}
  labels:
    app.kubernetes.io/name: open-webui
    app.kubernetes.io/managed-by: mothertree
    mothertree/component: llm
type: Opaque
stringData:
  client-secret: "${LLM_OIDC_CLIENT_SECRET}"

---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: open-webui
  namespace: ${NS_LLM}
  labels:
    app.kubernetes.io/name: open-webui
    app.kubernetes.io/managed-by: mothertree
    mothertree/component: llm
spec:
  replicas: ${LLM_MIN_REPLICAS}
  selector:
    matchLabels:
      app: open-webui
  strategy:
    # Recreate (not RollingUpdate): prod mounts a RWO PVC for conversation history,
    # so a surge pod cannot mount the volume the old pod still holds — that deadlocks
    # restarts. Matches the ollama Deployment for the same reason.
    type: Recreate
  template:
    metadata:
      labels:
        app: open-webui
        mothertree/component: llm
    spec:
      containers:
        - name: open-webui
          image: openwebui/open-webui:0.14.0
          ports:
            - name: http
              containerPort: 8080
              protocol: TCP
          env:
            - name: OLLAMA_BASE_URL
              value: "http://ollama.infra-llm.svc.cluster.local:11434"
            - name: WEBUI_AUTH
              value: "true"
            # Open WebUI defaults ENABLE_OPENAI_API to true with
            # https://api.openai.com/v1 and no API key. We use Ollama (or an
            # admin-configured external backend stored in webui.db), so disable
            # the default provider: otherwise Open WebUI polls api.openai.com
            # and the web-search gate mistakes it for the active backend.
            - name: ENABLE_OPENAI_API
              value: "false"
            - name: DEFAULT_MODELS
              value: "${LLM_MODEL}"
            # Native function calling lets the model chain MCP tools (e.g.
            # search_documents then read_document with the returned id).
            # Legacy FC is one-shot: Open WebUI makes a single separate
            # tool-selection call, so the main model never sees the tool
            # schemas and cannot use a tool result to invoke the next one.
            # (Legacy was forced earlier for the pinned llama3.2:1b model,
            # which could not emit native tool calls; see
            # docs/plans/llm/web-search.md.) This env seeds the
            # PersistentConfig value; deploy-llm-webui.sh also upserts it into
            # webui.db so the setting survives on PVC-backed prod databases
            # (where a pre-existing row would otherwise shadow the env).
            - name: DEFAULT_MODEL_PARAMS
              value: '{"function_calling": "native"}'
            # Stop models that loop on repeated tool calls; Open WebUI defaults
            # to 1024 iterations, which lets a small model spin indefinitely.
            - name: CHAT_RESPONSE_MAX_TOOL_CALL_ITERATIONS
              value: "8"
            # Attach the tenant docs-mcp connector to new chats by default
            # (model meta.toolIds; merged into every model by Open WebUI's
            # default model metadata). Rendered by deploy-llm-webui.sh; {} when
            # docs_enabled is false.
            - name: DEFAULT_MODEL_METADATA
              value: '${DOCS_MCP_DEFAULT_MODEL_METADATA}'
            - name: OAUTH_CLIENT_ID
              value: "open-webui"
            - name: OAUTH_CLIENT_SECRET
              valueFrom:
                secretKeyRef:
                  name: open-webui-oidc
                  key: client-secret
            - name: OPENID_PROVIDER_URL
              value: "https://${AUTH_HOST}/realms/${TENANT_KEYCLOAK_REALM}/.well-known/openid-configuration"
            - name: OAUTH_CODE_CHALLENGE_METHOD
              value: "S256"
            - name: ENABLE_OAUTH_SIGNUP
              value: "true"
            - name: DEFAULT_USER_ROLE
              value: "user"
            - name: ENABLE_LOGIN_FORM
              value: "false"
            - name: OAUTH_AUTO_REDIRECT
              value: "true"
            # Web search via the shared SearXNG service in infra-llm.
            # BYPASS_WEB_SEARCH_EMBEDDING_AND_RETRIEVAL is a narrow workaround
            # for the legacy-FC web-search collection RAG gap (page texts are
            # fed straight into the chat context instead of via the vector
            # store); it does not affect file/knowledge-base RAG. Under native
            # FC the forced-RAG handler is skipped and web search goes through
            # the injected search_web tool (requires builtin_tools). See
            # docs/plans/llm/web-search.md.
            - name: ENABLE_WEB_SEARCH
              value: "true"
            - name: WEB_SEARCH_ENGINE
              value: "searxng"
            - name: SEARXNG_QUERY_URL
              value: "http://searxng.infra-llm.svc.cluster.local:8080/search"
            - name: BYPASS_WEB_SEARCH_EMBEDDING_AND_RETRIEVAL
              value: "true"
            # Open WebUI filters /api/models for role 'user' through per-model
            # access control, dropping every non-registered model (plain
            # Ollama models) unless granted — regular users see an empty model
            # list. This is the documented escape hatch; the shared LLM has a
            # single model and per-model grants are not used.
            - name: BYPASS_MODEL_ACCESS_CONTROL
              value: "true"
            # Open WebUI appends its built-in evaluation-arena entry
            # ("Arena Model", id: arena-model) to /api/models by default
            # (ENABLE_EVALUATION_ARENA_MODELS defaults to true). We don't use
            # the battle/vote feature, so keep it out of users' model lists.
            - name: ENABLE_EVALUATION_ARENA_MODELS
              value: "false"
            # MCP connector for the tenant's docs-mcp service (search/read Docs
            # documents as the signed-in user). auth_type=system_oauth forwards
            # the user's Keycloak access token to docs-mcp. Rendered by
            # deploy-llm-webui.sh; empty list when docs_enabled is false.
            - name: TOOL_SERVER_CONNECTIONS
              value: '${DOCS_MCP_TOOL_SERVER_CONNECTIONS}'
          volumeMounts:
            - name: llm-data
              mountPath: /app/backend/data
          resources:
            requests:
              cpu: "${LLM_CPU_REQUEST}"
              memory: "${LLM_MEMORY_REQUEST}"
            limits:
              memory: "${LLM_MEMORY_LIMIT}"
          # First start downloads the embedding model from HuggingFace; allow
          # up to 10 minutes before liveness/readiness start failing it (a
          # 120s liveness delay could restart the pod mid-download and wipe
          # the emptyDir cache, restarting the download from zero).
          startupProbe:
            tcpSocket:
              port: 8080
            periodSeconds: 10
            failureThreshold: 60
          readinessProbe:
            tcpSocket:
              port: 8080
            initialDelaySeconds: 120
            periodSeconds: 10
          livenessProbe:
            tcpSocket:
              port: 8080
            initialDelaySeconds: 120
            periodSeconds: 30
      volumes:
        - name: llm-data
          ${LLM_WEBUI_STORAGE_VALUE}

---
apiVersion: v1
kind: Service
metadata:
  name: open-webui
  namespace: ${NS_LLM}
  labels:
    app.kubernetes.io/name: open-webui
    app.kubernetes.io/managed-by: mothertree
    mothertree/component: llm
spec:
  selector:
    app: open-webui
  ports:
    - name: http
      port: 80
      targetPort: 8080
  type: ClusterIP

---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: open-webui
  namespace: ${NS_LLM}
  labels:
    app.kubernetes.io/name: open-webui
    app.kubernetes.io/managed-by: mothertree
    mothertree/component: llm
  annotations:
    kubernetes.io/ingress.class: nginx
    nginx.ingress.kubernetes.io/proxy-body-size: "10m"
    nginx.ingress.kubernetes.io/proxy-read-timeout: "300"
    nginx.ingress.kubernetes.io/proxy-send-timeout: "300"
spec:
  ingressClassName: nginx
  tls:
    - hosts:
        - ${LLM_HOST}
      secretName: wildcard-tls-${TENANT_NAME}
  rules:
    - host: ${LLM_HOST}
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: open-webui
                port:
                  number: 80
