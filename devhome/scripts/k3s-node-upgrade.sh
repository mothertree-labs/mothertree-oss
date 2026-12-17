#!/bin/bash
# Upgrade k3s in the devhome k3d cluster in place:
#   sudo devhome/scripts/k3s-node-upgrade.sh rancher/k3s:v1.37.3-k3s1
#   sudo BK=<backup dir> devhome/scripts/k3s-node-upgrade.sh --rollback
# Run as root on the devhome box, while CI is idle.
#
# box.yml only creates the cluster ("exists" → skip), and k3d cannot change a
# server node's image, so a new k3s_image pin alone upgrades nothing. Deleting
# the cluster would also drop its datastore, CA, containerd image store and
# every deployed tenant. Instead this replaces the node container with one on
# the new image that takes over the old container's volumes (--volumes-from):
# same data dir, newer binary, which is k3s's supported upgrade path. Go one
# minor version at a time.
#
# What lives in the container's own layer (docker diff) and is carried over:
# k3d's entrypoint scripts, /etc/rancher/node/password (k3s refuses a node
# whose password doesn't match its stored secret) and Vector's checkpoints.
#
# The old container stays, stopped and detached, as <node>-prev, and the k3s
# server dir (datastore, certs, token) is snapshotted for --rollback. Remove
# both once the new version has proven itself:
#   docker rm k3d-devhome-server-0-prev   (no -v: the volumes are shared)
#   rm -rf <backup dir>                   (it holds the cluster CA keys and token)
set -euo pipefail
umask 077   # the backup holds the token, CA keys and every Secret in the datastore
NODE=k3d-devhome-server-0
PREV="${NODE}-prev"
NET=k3d-devhome
GUARD=/etc/mt-updates.d/guard

die() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "run as root"
command -v jq >/dev/null || die "jq is required"

if [ "${1:-}" = "--rollback" ]; then
  : "${BK:?set BK to the backup dir the upgrade printed}"
  J="$BK/inspect.json"
  [ -f "$J" ] && [ -f "$BK/k3s-server.tgz" ] || die "no upgrade backup in $BK"
  IP=$(jq -r ".[0].NetworkSettings.Networks[\"$NET\"].IPAddress" "$J")
  VOL=$(jq -r '.[0].Mounts[]|select(.Destination=="/var/lib/rancher/k3s")|.Source' "$J")
  [ -d "$VOL/server/db" ] || die "k3s data volume not found ($VOL)"
  tar -tzf "$BK/k3s-server.tgz" >/dev/null || die "$BK/k3s-server.tgz is unreadable; not touching the data dir"
  docker stop -t 60 "$NODE" || true
  docker rm "$NODE"
  rm -rf "${VOL:?}/server" && tar -C "$VOL" -xzf "$BK/k3s-server.tgz"
  docker rename "$PREV" "$NODE"
  docker network connect --ip "$IP" "$NET" "$NODE"
  docker update --restart=unless-stopped "$NODE" >/dev/null
  docker start "$NODE"
  echo "rolled back to $(jq -r '.[0].Config.Image' "$J")"
  exit 0
fi

NEW_IMG="${1:?usage: $0 rancher/k3s:<tag> | --rollback}"
[[ "$NEW_IMG" =~ ^rancher/k3s:v[0-9]+\.[0-9]+\.[0-9]+-k3s[0-9]+$ ]] || die "not a rancher/k3s release tag: $NEW_IMG"
[ -z "$(docker ps -aq -f name="^${PREV}\$")" ] || die "$PREV exists from an earlier upgrade; remove it first"
[ -n "$(docker ps -q -f name="^${NODE}\$" -f status=running)" ] || die "$NODE is not running"
[ "$(docker inspect -f '{{.Config.Image}}' "$NODE")" != "$NEW_IMG" ] || die "$NODE already runs $NEW_IMG"
if [ -x "$GUARD" ]; then "$GUARD" || die "CI is busy (update guard); try again when it is idle"; fi
docker pull -q "$NEW_IMG" >/dev/null

BK=/srv/devhome/k3s-upgrade-$(date -u +%Y%m%dT%H%MZ)
mkdir -p "$BK/carry" && chmod 700 "$BK"
J="$BK/inspect.json"
docker inspect "$NODE" > "$J"
IP=$(jq -r ".[0].NetworkSettings.Networks[\"$NET\"].IPAddress" "$J")
VOL=$(jq -r '.[0].Mounts[]|select(.Destination=="/var/lib/rancher/k3s")|.Source' "$J")
[ -n "$IP" ] && [ "$IP" != null ] || die "no address on $NET"
[ -d "$VOL/server/db" ] || die "k3s data volume not found ($VOL)"
# The flags docker create sets below are fixed; refuse if k3d made the node differently.
flags=$(jq -c '.[0].HostConfig|[.Privileged, .Init, .CgroupnsMode, .SecurityOpt, .UsernsMode, (.Tmpfs|keys)]' "$J")
[ "$flags" = '[true,true,"private",["label=disable"],"host",["/run","/var/run"]]' ] \
  || die "node runtime flags differ from what this script recreates: $flags"
echo "node $NODE ($IP), $(jq -r '.[0].Config.Image' "$J") -> $NEW_IMG; backup in $BK"

docker exec "$NODE" kubectl get pods -A -o wide > "$BK/pods-before.txt" || true

for f in /bin/k3d-entrypoint.sh /bin/k3d-entrypoint-cgroupv2.sh /bin/k3d-entrypoint-dns.sh \
         /bin/k3d-entrypoint-mounts.sh /etc/rancher/node/password; do
  mkdir -p "$BK/carry$(dirname "$f")"
  docker cp "$NODE:$f" "$BK/carry$f"
done
if docker exec "$NODE" test -d /var/lib/vector; then
  mkdir -p "$BK/carry/var/lib"
  docker cp "$NODE:/var/lib/vector" "$BK/carry/var/lib/"
fi

mapfile -t LABELS < <(jq -r '.[0].Config.Labels|to_entries[]|select(.key|startswith("org.opencontainers")|not)|"--label=\(.key)=\(.value)"' "$J")
mapfile -t PORTS < <(jq -r '.[0].HostConfig.PortBindings|to_entries[]|.key as $k|.value[]|"--publish=\(.HostIp):\(.HostPort):\($k)"' "$J")
mapfile -t CMD < <(jq -r '.[0].Config.Cmd[]' "$J")
ENVF="$BK/env"; ( umask 077; jq -r '.[0].Config.Env[]|select(startswith("K3S_") or startswith("K3D_"))' "$J" > "$ENVF" )
[ "${#PORTS[@]}" -gt 0 ] && [ "${#CMD[@]}" -gt 0 ] && [ -s "$ENVF" ] || die "could not read the node's ports, command or env"

docker stop -t 120 "$NODE"
tar -C "$VOL" -czf "$BK/k3s-server.tgz" server
docker rename "$NODE" "$PREV"
docker update --restart=no "$PREV" >/dev/null
docker network disconnect "$NET" "$PREV"

docker create --name "$NODE" --hostname "$NODE" \
  --privileged --init --cgroupns=private --userns=host --security-opt label=disable \
  --tmpfs /run --tmpfs /var/run --restart unless-stopped \
  --network "$NET" --ip "$IP" \
  --volumes-from "$PREV" \
  --env-file "$ENVF" \
  "${LABELS[@]}" "${PORTS[@]}" \
  --entrypoint /bin/k3d-entrypoint.sh \
  "$NEW_IMG" "${CMD[@]}" >/dev/null
docker cp "$BK/carry/bin/." "$NODE:/bin/"
docker cp "$BK/carry/etc/rancher" "$NODE:/etc/"
[ ! -d "$BK/carry/var/lib/vector" ] || docker cp "$BK/carry/var/lib/vector" "$NODE:/var/lib/"
docker start "$NODE" >/dev/null

want="${NEW_IMG#*:v}"; want="${want%%-*}"
node_ready() { grep -q " Ready .* v${want}+" <<<"$(docker exec "$NODE" kubectl get nodes --no-headers 2>/dev/null)"; }
for _ in $(seq 1 60); do
  node_ready && break
  sleep 10
done
node_ready \
  || die "node not Ready on v${want} after 10 min; inspect, or roll back: BK=$BK $0 --rollback"
echo "node Ready on v${want}. Check pods against $BK/pods-before.txt; rollback: BK=$BK $0 --rollback"
