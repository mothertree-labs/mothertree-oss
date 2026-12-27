apiVersion: v1
kind: ConfigMap
metadata:
  name: docs-config
  namespace: docs
  labels:
    app.kubernetes.io/name: docs
    app.kubernetes.io/part-of: mother-tree
data:
  # Django settings
  DJANGO_ALLOWED_HOSTS: "${DOCS_HOST},*.${BASE_DOMAIN},backend"
  # mt_settings (ConfigMap docs-mt-python, mounted at /app/mt_settings.py)
  # subclasses upstream impress.settings.Production: MediaMiddleware first,
  # storage_backends.LinodeS3Boto3Storage as the default storage, and the
  # mt_patches app (invitation-email link). django-configurations picks the
  # class named by DJANGO_CONFIGURATION from that module, so it must stay
  # "Production".
  DJANGO_SETTINGS_MODULE: "mt_settings"
  DJANGO_CONFIGURATION: "Production"
  DJANGO_DEBUG: "False"
  
  # Database settings (cross-namespace: PgBouncer in infra-db routes to external PG VM)
  # Database name and user are tenant-specific to avoid conflicts
  DB_HOST: "${PG_HOST}"
  DB_PORT: "5432"
  DB_NAME: "${DOCS_DB_NAME}"
  DB_USER: "${TENANT_DB_USER}"
  # Keep DB connections alive for 10 minutes to reduce connection churn
  # during rolling deploys (Django default is 0 = close after each request)
  CONN_MAX_AGE: "600"
  
  # Redis settings
  REDIS_HOST: "redis"
  REDIS_PORT: "6379"
  
  # S3 Storage settings (s3.* from tenant config; config.sh defaults the
  # endpoint to https://<s3.cluster>.linodeobjects.com, virtual-host style).
  # Browsers follow presigned URLs on this endpoint, so it must be public.
  AWS_S3_ENDPOINT_URL: "${S3_ENDPOINT}"
  AWS_S3_REGION_NAME: "${S3_CLUSTER}"
  AWS_STORAGE_BUCKET_NAME: "${BUCKET_NAME}"
  AWS_S3_SIGNATURE_VERSION: "s3v4"
  AWS_S3_ADDRESSING_STYLE: "${S3_ADDRESSING_STYLE}"
  AWS_S3_USE_SSL: "${S3_USE_SSL}"
  AWS_ENDPOINT_URL_S3: "${S3_ENDPOINT}"
  # AWS_S3_CUSTOM_DOMAIN intentionally unset when using bucket endpoint
  AWS_S3_URL_PROTOCOL: "https:"
  MEDIA_BASE_URL: "https://${DOCS_HOST}"
  
  # Linode Object Storage compatibility settings (the storage backend itself
  # is selected in mt_settings.py, not by an environment variable)
  AWS_S3_DEFAULT_ACL: "private"
  AWS_S3_VERIFY: "False"
  AWS_S3_FILE_OVERWRITE: "False"
  
  # CORS settings
  CORS_ALLOWED_ORIGINS: "https://${DOCS_HOST}"
  
  # SSL settings
  SECURE_SSL_REDIRECT: "True"
  SECURE_PROXY_SSL_HEADER: "HTTP_X_FORWARDED_PROTO,https"
  
  # Session/Cookie settings for OIDC across subdomains
  SESSION_COOKIE_SECURE: "True"
  SESSION_COOKIE_SAMESITE: "None"
  SESSION_COOKIE_DOMAIN: "${COOKIE_DOMAIN}"
  # Session duration - 30 days to match offline token and Remember Me lifespan
  # Offline tokens (30-day lifetime) keep OIDC refresh working beyond SSO session expiry
  SESSION_COOKIE_AGE: "2592000"
  CSRF_COOKIE_SECURE: "True"
  CSRF_TRUSTED_ORIGINS: "https://${DOCS_HOST},https://${AUTH_HOST}"
  
  # Email backend — authenticated submission to the tenant's Stalwart on port 588.
  # Host/port/username/password come from the `smtp-credentials` Secret
  # provisioned by scripts/provision-smtp-service-accounts (mapped into env vars
  # in backend-deployment.yaml). STARTTLS is required on Stalwart:588.
  EMAIL_BACKEND: "django.core.mail.backends.smtp.EmailBackend"
  EMAIL_USE_TLS: "True"
  EMAIL_USE_SSL: "False"
  DEFAULT_FROM_EMAIL: "mothertree docs <noreply@${SMTP_DOMAIN}>"

  # Impress/LaSuite Docs specific email settings (host/port/user/password from Secret)
  DJANGO_EMAIL_USE_TLS: "True"
  DJANGO_EMAIL_FROM: "mothertree docs <noreply@${SMTP_DOMAIN}>"
  DJANGO_EMAIL_BRAND_NAME: "mothertree docs"
  # Logo shown in invitation/share emails — served by the docs frontend from
  # the docs-email-assets ConfigMap (unset upstream default renders src="None")
  DJANGO_EMAIL_LOGO_IMG: "https://${DOCS_HOST}/email-assets/logo-email.png"
  # Base URL for links in emails (impress >= 4.5). Without it upstream falls
  # back to the django.contrib.sites domain, which nothing sets any more;
  # mt_patches refuses to start if this is empty.
  DJANGO_EMAIL_URL_APP: "https://${DOCS_HOST}"
  
  # Logging
  LOG_LEVEL: "INFO"
  
  # Admin user
  DJANGO_SUPERUSER_EMAIL: "admin@${BASE_DOMAIN}"
  DJANGO_SUPERUSER_PASSWORD: "${DJANGO_SUPERUSER_PASSWORD}"
  
  # OIDC settings for Keycloak (realm name is tenant-specific)
  # Browser-facing endpoints use external AUTH_HOST (user's browser redirects here)
  OIDC_OP_AUTHORIZATION_ENDPOINT: "https://${AUTH_HOST}/realms/${TENANT_KEYCLOAK_REALM}/protocol/openid-connect/auth"
  OIDC_OP_LOGOUT_ENDPOINT: "https://${AUTH_HOST}/realms/${TENANT_KEYCLOAK_REALM}/protocol/openid-connect/logout"
  # Server-side endpoints use internal Keycloak URL to avoid PROXY protocol issue
  # (in-cluster traffic to external URL bypasses NodeBalancer → ECONNRESET)
  OIDC_OP_TOKEN_ENDPOINT: "${KEYCLOAK_INTERNAL_URL}/realms/${TENANT_KEYCLOAK_REALM}/protocol/openid-connect/token"
  OIDC_OP_USER_ENDPOINT: "${KEYCLOAK_INTERNAL_URL}/realms/${TENANT_KEYCLOAK_REALM}/protocol/openid-connect/userinfo"
  OIDC_OP_JWKS_ENDPOINT: "${KEYCLOAK_INTERNAL_URL}/realms/${TENANT_KEYCLOAK_REALM}/protocol/openid-connect/certs"
  OIDC_RP_CLIENT_ID: "docs-app"
  OIDC_RP_SIGN_ALGO: "RS256"
  OIDC_RP_SCOPES: "openid email profile"
  OIDC_RP_REDIRECT_URI: "https://${DOCS_HOST}/api/v1.0/callback/"
  LOGIN_REDIRECT_URL: "https://${DOCS_HOST}"
  LOGOUT_REDIRECT_URL: "https://${DOCS_HOST}"

  # OIDC resource server for docs-mcp: the MCP service forwards the caller's
  # Open WebUI/Keycloak access token unchanged to /external_api/v1.0. Docs
  # introspects it as docs-app (the open-webui client carries an audience mapper
  # adding docs-app to its access tokens) and applies normal document ACLs.
  # Rendered by deploy-docs.sh: enabled only when features.llm_enabled is true
  # (the docs-mcp connector is the only client).
  OIDC_RESOURCE_SERVER_ENABLED: "${DOCS_OIDC_RESOURCE_SERVER_ENABLED}"
  OIDC_OP_URL: "https://${AUTH_HOST}/realms/${TENANT_KEYCLOAK_REALM}"
  OIDC_OP_INTROSPECTION_ENDPOINT: "${KEYCLOAK_INTERNAL_URL}/realms/${TENANT_KEYCLOAK_REALM}/protocol/openid-connect/token/introspect"
  OIDC_RS_CLIENT_ID: "docs-app"
  OIDC_RS_AUDIENCE_CLAIM: "client_id"
  OIDC_RS_ALLOWED_AUDIENCES: "open-webui"
  # Actions exposed through /external_api/v1.0 for the MCP tools (Python
  # literal, not JSON: settings' DictValue parses with ast.literal_eval).
  EXTERNAL_API: '${DOCS_EXTERNAL_API}'

  # Account portal URL (for guest invitation email links) — the /guest-landing
  # route lives on the account portal, NOT the admin portal
  ACCOUNT_PORTAL_URL: "https://${ACCOUNT_HOST}"

  # Collaboration server (yhub, impress >= 6). The browser opens the websocket
  # on COLLABORATION_WS_URL + "/<document id>"; its last segment is YHUB_ORG,
  # which the backend and yhub must agree on. The backend reaches yhub
  # in-cluster (document creation, duplication, formatted-content, deletions,
  # the migration backfill, and yhub's JWKS) — never through the ingress,
  # which does not publish those routes.
  COLLABORATION_WS_URL: "wss://${DOCS_HOST}/collaboration/ws/v1/docs"
  YHUB_API_BASE_URL: "http://yhub:3002"
  YHUB_ORG: "docs"
  # Celery (impress >= 6 relies on a worker: websocket re-checks when an access
  # is revoked, deletions in yhub, mention/ask-for-access mails). Upstream's
  # default spelled out: the backend's own redis, db 0.
  DJANGO_CELERY_BROKER_URL: "redis://redis:6379/0"

  # Reverse proxies in front of the backend that append to X-Forwarded-For.
  # ingress-nginx resolves the client (PROXY protocol from the NodeBalancer,
  # X-Forwarded-For only when that peer is a trusted Cloudflare address) and
  # sends `proxy_set_header X-Forwarded-For $remote_addr` (checked in the
  # controller's rendered nginx.conf), so the backend sees a single entry and
  # the throttles key anonymous requests on it.
  # Unset, a client could vary the header to escape its rate limit.
  NUM_PROXIES: "1"
  # Skip the "Start Writing" splash page — go straight to Keycloak login
  FRONTEND_HOMEPAGE_FEATURE_ENABLED: "false"
