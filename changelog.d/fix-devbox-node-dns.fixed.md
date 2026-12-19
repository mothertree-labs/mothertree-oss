- **devbox: recover when the host's DNS changes after the cluster starts**. Docker
  copies the host resolvers into the k3d node once at start, so a DHCP/VPN/Wi-Fi
  DNS change left pods unable to resolve external names (Keycloak's magic-link
  download, Synapse's pip install, the portals failing OIDC discovery). `doctor`
  now detects it and `up` restarts the node to pick up the new resolvers.
