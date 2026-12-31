- **devbox: host search domains no longer break cluster DNS for musl-based
  pods.** Docker copies the host's `search` domains into the k3d node and
  kubelet appends them to every pod's resolver; when a host search suffix
  answers NODATA (e.g. a wildcard DNS zone), musl-based images such as the
  Docs backend fail to resolve cluster service FQDNs like
  `pgbouncer.infra-db.svc.cluster.local`. `scripts/devbox up` now strips the
  node resolver's search/domain lines and recreates non-`kube-system` pods so
  they pick up the clean search path; `scripts/devbox doctor` reports it too.
