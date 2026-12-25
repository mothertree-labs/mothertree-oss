# Minimal MCP server for Docs (search + read documents).
#
# Runs in the docs namespace so it can reach `http://backend:8000` directly and
# reuses the Docs backend's OIDC resource-server API. It forwards the caller's
# Open WebUI/Keycloak token unchanged to Docs and holds no credentials itself.
apiVersion: apps/v1
kind: Deployment
metadata:
  name: docs-mcp
  namespace: ${NS_DOCS}
  labels:
    app.kubernetes.io/name: docs-mcp
    app.kubernetes.io/component: mcp
    app.kubernetes.io/part-of: mother-tree
spec:
  replicas: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: docs-mcp
  template:
    metadata:
      labels:
        app.kubernetes.io/name: docs-mcp
        app.kubernetes.io/component: mcp
        app.kubernetes.io/part-of: mother-tree
    spec:
      automountServiceAccountToken: false
      containers:
        - name: docs-mcp
          image: ${DOCS_MCP_IMAGE}
          imagePullPolicy: IfNotPresent
          ports:
            - name: http
              containerPort: 8765
              protocol: TCP
          env:
            - name: DOCS_API_URL
              value: "http://backend:8000"
            - name: DOCS_PUBLIC_URL
              value: "https://${DOCS_HOST}"
            - name: DOCS_MCP_MAX_CHARS
              value: "20000"
            - name: MCP_HOST
              value: "0.0.0.0"
            - name: MCP_PORT
              value: "8765"
            - name: MCP_PATH
              value: "/mcp"
            - name: MCP_ALLOWED_HOSTS
              value: "docs-mcp:8765,docs-mcp.${NS_DOCS}.svc.cluster.local:8765,localhost:8765"
            - name: HOME
              value: "/tmp"
            - name: PYTHONDONTWRITEBYTECODE
              value: "1"
          readinessProbe:
            tcpSocket:
              port: 8765
            initialDelaySeconds: 3
            periodSeconds: 5
          livenessProbe:
            tcpSocket:
              port: 8765
            initialDelaySeconds: 10
            periodSeconds: 30
          resources:
            requests:
              cpu: 25m
              memory: 64Mi
            limits:
              memory: 256Mi
          securityContext:
            allowPrivilegeEscalation: false
            capabilities:
              drop: ["ALL"]
            readOnlyRootFilesystem: true
          volumeMounts:
            - name: tmp
              mountPath: /tmp
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001
        runAsGroup: 10001
        seccompProfile:
          type: RuntimeDefault
      volumes:
        - name: tmp
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  name: docs-mcp
  namespace: ${NS_DOCS}
  labels:
    app.kubernetes.io/name: docs-mcp
    app.kubernetes.io/component: mcp
    app.kubernetes.io/part-of: mother-tree
spec:
  selector:
    app.kubernetes.io/name: docs-mcp
  ports:
    - name: http
      port: 8765
      targetPort: 8765
  type: ClusterIP
