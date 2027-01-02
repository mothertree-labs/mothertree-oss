# devhome — dev + CI on one box

`devhome` is the dev-class environment CI tests against. Its whole footprint
(the dev Kubernetes cluster, the CI host, and PostgreSQL) runs on **one machine**,
and the same CI host also runs the prod deploys. It replaced the on-demand dev
LKE cluster and the Linode CI VM.
That machine is a small server at home (it was rehearsed on a Linode first;
`box_enabled` in the Terraform still creates that stand-in). The only public
part is a 1 GB "periscope" node:

```
internet ──► periscope (nanode, public IP; DNS for *.devhome.<domain> points here)
               │  HAProxy L4 forward — PROXY v2 on every port
               │  iptables DNAT for UDP media (Jitsi JVB)
               ▼  over the dev tailnet (Headscale)
             devhome box ─ HAProxy ─► k3d cluster "devhome" (single k3s node)
                         ├─ devhome-pg  (VM-like container: systemd + sshd, tag:postgres)
                         └─ devhome-ci  (VM-like container: Woodpecker, tag:ci)
```

* **Same scripts, same manifests.** `deploy_infra`, `create_env` and the
  `.woodpecker` pipelines run unchanged. Two config settings select the differences:
  * The env name is dev-class (`dev*`), so it gets the relaxed dev behaviour
    (`mt_is_dev_class` in `scripts/lib/common.sh`).
  * `cluster.platform: k3s` is set in `config/platform/infra/devhome.config.yaml`.
    `scripts/lib/platform.sh` reads it.
* **What k3s changes:**
  * The Linode Cloud Firewall Controller is skipped.
  * `linode-block-storage*` StorageClasses are served by local-path
    (`apps/manifests/k3s/storageclasses.yaml`).
  * The public ingress IP is `cluster.public_ip`, the periscope, and not the
    ServiceLB address (`mt_ingress_public_ip`).
  * JVB advertises the periscope IP as its media address (`JVB_PUBLIC_IP`, set by
    `apps/deploy-jitsi.sh` on k3s). The periscope DNATs the media UDP port to the box.
    `--node-external-ip` is deliberately not used: k3s would then advertise
    that address as the `kubernetes` Service endpoint, and pods could not reach it.
  * Cluster CIDRs match LKE: pods `10.2.0.0/16`, services `10.128.0.0/16`.
* **VM-like containers.** The PostgreSQL and CI containers run systemd and sshd,
  so the existing VM playbooks configure them as they would a Linode VM:
  * PostgreSQL: the postgres play in `ansible/playbook.yml`, via
    `manage_infra -e devhome --ansible`.
  * CI: `ci/ansible/playbook.yml`.
* **One PgBouncer replica.** Its pod anti-affinity is hard and there is one node,
  so set `pgbouncer.replicas: 1` and double `default_pool_size` (20 instead of
  dev's 10 × 2 pods). PgBouncer runs in session mode: during a Stalwart rolling
  update the old pod keeps its whole pool, and at 10 the new pod never becomes Ready.
* **Outbound mail goes through the periscope.** Residential ISPs block
  outbound TCP 25, so Stalwart cannot deliver to MX directly.
  The periscope runs a relay-only Postfix on its tailnet address
  (`devhome_mail_relay_port`, default 2525) that accepts only the box's tailnet
  address, and `mail.smtp_relay` in `config/platform/infra/devhome.config.yaml`
  points Stalwart's relay route at it (`apps/deploy-stalwart.sh`). The public
  :25 stays HAProxy's inbound forward.
* **One pipeline at a time.** The CI host leases a single pool slot
  (`CI_POOL_SLOTS=pool1`). It deploys with `MT_CI_DEV_ENV=devhome` and reads
  the cluster kubeconfig from `MT_CI_DEV_KUBECONFIG_FILE` (`/home/woodpecker/.kube/devhome.yaml`, placed by `devhome/ansible/ci-bootstrap.yml`). These are Woodpecker
  global env vars.

## Bring-up (from an operator machine)

Private inputs live in `config/platform/devhome/` (committed to the private
platform repo, like `ci/ansible-vars.yml`): `inventory.yml`, `ci-inventory.yml`,
`ansible-vars.yml`, `ci-ansible-vars.yml` and `terraform.tfvars`.
`ansible-vars.yml` holds single-use Headscale pre-auth keys (mint tagged ones
through the Headscale API: box `tag:k8s-node`+`tag:operator`, PG `tag:postgres`,
CI `tag:ci`, periscope `tag:periscope`), the forwarded ports and the box's
base-OS settings. Never give the periscope `tag:router`: the ACL grants that
tag `*:*`, so the one internet-facing machine would reach the whole tailnet.

The operator machine only needs SSH to the box on the LAN. Everything else is
reached through it: the VM-like containers on its docker network, and the
periscope on its tailnet address (the periscope's public SSH is limited to
`operator_ips`). Below, `-i …` is `-i config/platform/devhome/inventory.yml -e
@config/platform/devhome/ansible-vars.yml`.

1. **Periscope machine:**
   `cd devhome/terraform && terraform apply -var-file=../../config/platform/devhome/terraform.tfvars`.
2. **Box base OS:** install Ubuntu 24.04 with the operator account and its SSH
   key, then `ansible-playbook -i … --ask-become-pass devhome/ansible/host-base.yml`
   (passwordless sudo, keys-only SSH, wired netplan, optionally on a VLAN,
   root LV grown to the disk, daily updates in `devhome_updates_window`; see
   "Updates" below). The
   netplan apply drops the LAN for up to ~90 s while DHCP/ARP settle.
3. **Box, first pass:** `ansible-playbook -i … devhome/ansible/box.yml`. It
   joins the tailnet and prints the box's tailnet IP. Set `box_tailscale_ip`.
4. **Periscope:** first give its Headscale the `tag:periscope` rule: set
   `headscale.periscope` (the box's tailnet IP and the forwarded ports) in that
   env's infra config and run `manage_infra -e <env> --ansible --limit=headscale`.
   Then run `ansible-playbook -i … devhome/ansible/periscope.yml` (HAProxy, UDP
   DNAT and the mail relay, all aimed at `box_tailscale_ip`). It fails unless
   the node's only tag is `tag:periscope`, and it probes the box: the forwarded
   TCP ports must be reachable and SSH and 6443 must not be.
5. **Box, second pass:** run `box.yml` again. It creates the k3d cluster, HAProxy,
   dnsmasq and the VM-like containers. HAProxy accepts PROXY headers on the
   tailnet address only from `periscope_tailscale_ip`. Copy
   `/root/devhome-kubeconfig.yaml` from the box to `kubeconfig.devhome.yaml`.
6. **PostgreSQL:**
   * `ansible-playbook -i … devhome/ansible/pg-prepare.yml` (the VM's cloud-init
     steps: C-locale initdb, `postgres_exporter`, and the tailnet join). Put the
     address it prints in `pgbouncer.pg_vm_tailscale_ip` and `POSTGRES_SERVER_IP`
     (`config/platform/infra/terraform-outputs.devhome.env`).
   * `ANSIBLE_SSH_ARGS="-o ProxyJump=<operator>@<box>" manage_infra -e devhome --ansible --limit=postgres`.
     A fresh database cannot reuse an old pgBackRest stanza in the bucket:
     move `pgbackrest/` aside first (`stanza-create` fails with error 028).
   * `devhome/scripts/pg-bootstrap.sh -e devhome -t <infra-tenant> root@172.30.0.10 -o ProxyJump=<operator>@<box>`.
7. **CI:** `ansible-playbook -i config/platform/devhome/ci-inventory.yml -e
   @config/platform/devhome/ci-ansible-vars.yml devhome/ansible/ci-bootstrap.yml`,
   then the same with `ci/ansible/playbook.yml`.
8. **Cluster:** `deploy_infra -e devhome`, `manage_infra -e devhome --dns`, then
   `create_env -e devhome -t <tenant>`.

## Ports

Each tenant's Stalwart and JVB ports must be listed in **four places**:
* `devhome_forward_tcp` / `devhome_forward_udp` (Ansible);
* `headscale.periscope.tcp_ports` / `udp_ports` in the infra config of the
  Headscale devhome uses (the `tag:periscope` ACL rule). A port that is
  missing there is dropped on the tailnet. `periscope.yml` catches a missing
  TCP port but not a missing UDP one;
* `mail_tcp_ports` / `media_udp_ports` (Terraform firewall);
* the k3d port publishes, which are fixed when the cluster is created.
  Adding a tenant later means recreating the k3d cluster.

## Moving to a real home box (done 2026-11-08)

1. Set `box_enabled = false` and re-apply Terraform. That destroys the Linode
   stand-in and keeps the periscope.
2. Install Ubuntu 24.04 on the home box and point the `box` inventory entry at
   it (LAN hostname, the non-root operator account).
3. Run the bring-up from step 2.

The periscope reaches the box over the tailnet, so the home router needs no
port forwards.

## Optional: Beszel monitoring agent

`box.yml` can install a [Beszel](https://beszel.dev) agent for an operator's
own Beszel hub (`tasks/beszel-agent.yml`, tag `beszel`). It is off unless the
private vars set `devhome_beszel_enabled: true` and `devhome_beszel_hub_key`
(the hub's public SSH key). The hub dials the box on TCP 45876
(`devhome_beszel_port`); the agent never connects out. The version is pinned
(`beszel_agent_version`, moved by Renovate) and never self-updates. Apply a
change with `ansible-playbook … devhome/ansible/box.yml --tags beszel`.

The `beszel` user is in `docker` for container stats, which is root-equivalent
on this box. It is deliberately not in `disk` (raw block-device access would
expose every secret on disk and would only add S.M.A.R.T. data) and not in
`systemd-journal`. The agent listens on every interface, but systemd's per-unit
IP filter (`IPAddressAllow`) drops traffic from anything except the hub's
address (`devhome_beszel_hub_ip`) and loopback, so the docker networks (CI) and
the tailnet cannot reach it. The tarball's sha256 is pinned next to the version
(`beszel_agent_sha256`); a version bump must update both.

## Home network isolation

The box runs PR code as root (CI) and holds deploy secrets, so it is kept away
from the rest of the home network in two layers:

* **Gateway (the real boundary):** the box lives on its own VLAN
  (`devhome_vlan_id`, tagged by the box in `host-base.yml`). The gateway
  firewall blocks that VLAN from every internal network and from the gateway's
  own management, and allows only DHCP and DNS to the gateway. The VLAN is
  IPv4-only (no RA, no DHCPv6), matching the IPv4 firewall rules.
* **On the box (second layer):** the `DEVHOME-NO-LAN` chain in `box.yml`
  rejects new connections from any container out of the uplink interfaces to
  private ranges.

The box's switch port carries the devhome VLAN only: native VLAN "None"
and that one VLAN allowed tagged (the box keeps tagging it itself). Untagged
frames and frames tagged with any other VLAN ID are dropped by the switch, so
root on the box cannot step onto another network by dropping or changing the
tag. Re-check it after any switch change (a reset of the switch silently
reopens the box onto the home LAN). The commands below spot-check untagged
frames and VLAN 1; probe your other VLAN IDs the same way. Run them from the host as root (nothing is
configured; `-s /bin/true` only reports the lease):

```bash
busybox udhcpc -i eno1 -n -q -t 4 -T 3 -s /bin/true -f      # untagged: "no lease"
ip link add link eno1 name vt1 type vlan id 1 && sysctl -qw net.ipv6.conf.vt1.disable_ipv6=1 \
  && ip link set vt1 up && busybox udhcpc -i vt1 -n -q -t 4 -T 3 -s /bin/true -f; ip link del vt1   # "no lease"
busybox udhcpc -i vlan<ID> -n -q -t 4 -T 3 -s /bin/true -f    # control: a lease from the gateway
```

A `tcpdump -e -nn -i eno1` on the bare NIC should show inbound frames tagged
with the devhome VLAN (`devhome_vlan_id`) only (the inner `ethertype IPv4` after `vlan <ID>` is not
an untagged frame).

**Boot order and DNS.** Docker hands each container the host's upstream DNS
servers when it starts it. `box.yml` holds docker back
(`devhome-wait-dns`) until the host has a DNS server from DHCP; without that,
a slow lease after a power cut (the switch port can take over two minutes)
leaves every pod unable to resolve names. The flip side: while the host has
no upstream DNS, docker (and any `systemctl restart docker`, including one
from an apt upgrade) stays in `activating`; `journalctl -u docker` shows
`devhome-wait-dns: no upstream DNS server ... holding docker`. If pods report `bad address` after
some other host DNS change, `docker restart k3d-devhome-server-0`.

**Switching the network is a one-way door without console access.** WiFi is
not configured on a VLAN box, so if the VLAN doesn't come up after a netplan
change, the box is unreachable. Arm a timed rollback before applying, e.g.:

```bash
sudo sh -c 'umask 077; tar -C /etc -czf /root/netplan-prev.tgz netplan'   # may hold a WiFi PSK
sudo rm -f /run/devhome-net-ok        # a stale flag would disarm the watchdog
sudo systemd-run --unit=devhome-net-watchdog --collect bash -c '
  for i in $(seq 1 120); do sleep 5; [ -f /run/devhome-net-ok ] && exit 0; done
  rm -rf /etc/netplan && tar -C /etc -xzf /root/netplan-prev.tgz && netplan apply'
# run host-base.yml, find the box at its new address, then:
sudo touch /run/devhome-net-ok && sudo rm -f /root/netplan-prev.tgz
```

Don't start this near the box's update window (`devhome_updates_window`):
a reboot inside the window kills the watchdog without restoring. If the
watchdog does roll back, the box is on its previous network again, which may be
the un-isolated LAN; check `ip -br a` before trusting the isolation.

## Upgrading k3s

`box.yml` only creates the cluster, so a new `k3s_image` pin upgrades nothing
on an existing box, and k3d cannot change a server node's image. Upgrade in
place instead, while CI is idle, one minor version at a time:

```bash
sudo devhome/scripts/k3s-node-upgrade.sh rancher/k3s:<tag>   # e.g. v1.37.3-k3s1
```

The script replaces the node container with one on the new image that takes
over the old container's volumes, so the datastore, certificates, cached
images and every deployed tenant stay. It waits for the node to be Ready on the
new version and prints a backup dir that holds a snapshot of the k3s server
dir and the pod list from before. Roll back with
`sudo BK=<backup dir> devhome/scripts/k3s-node-upgrade.sh --rollback`. Once
the new version has run CI cleanly, `docker rm k3d-devhome-server-0-prev`
(without `-v`: the volumes are shared) and delete the backup dir, which holds
the cluster's CA keys, token and Secrets. Then bump `k3s_image` in `box.yml` to
the same tag, so a rebuilt box gets it. Pick a tag from k3s's stable channel
(`https://update.k3s.io/v1-release/channels`), not just the newest GitHub
release, which may still be a prerelease, and keep the minor version at or
below prod's Kubernetes.

## Cluster image pruning

Kubelet only garbage-collects unused images at 85% of the filesystem under
`/var/lib/rancher/k3s`, which on the box is the root fs that devhome-pg and
devhome-ci share. `devhome-image-prune.timer` (`box.yml`, tag `image-prune`)
fires daily at 06:30 US Pacific, after the update window. It waits up to 1 h for
CI to go idle (the update guard, `/etc/mt-updates.d/guard`) and runs
`crictl rmi --prune` in `k3d-devhome-server-0`, which removes only images no
container uses.

* **Status:** `journalctl -t devhome-image-prune` (images removed, root fs
  before → after). The "after" figure is read once containerd's snapshot GC
  settles (up to 15 min), since most of the space is freed after the removals.
  A skipped day, or any error output from `crictl` (whose per-call timeout is
  raised from 2 s to 5 min; the unit's overall limit is 2 h), leaves the unit failed.
* **Run it now:** `sudo systemctl start devhome-image-prune`.
* **Apply only this:** `ansible-playbook -i … devhome/ansible/box.yml --tags image-prune`.

## Updates

Every devhome machine installs every pending update from every apt origin it
has, once a day, through `ansible/tasks/unattended-upgrades.yml` (shared with
the external VMs). `mt-updates.timer` fires at the host's window, given in US
Pacific time (`OnCalendar=… America/Los_Angeles`, so DST-correct on these UTC
hosts), and runs `/usr/local/sbin/mt-updates`. Packages install every day,
but a reboot a package requires waits for the weekly reboot night
(`uu_reboot_day`, default `Tue`: the night between Monday and Tuesday,
Pacific); on other days it is only logged. The stock
`apt-daily-upgrade.timer` is masked. Windows are private vars in
`config/platform/devhome/ansible-vars.yml`: `devhome_updates_window` (the box)
and `periscope_updates_window`.

* **One window for the box and its containers.** devhome-pg and devhome-ci
  have no timer of their own. The box's run waits until CI is idle (no live
  child of `woodpecker-agent`, up to 2 h, else it skips the day), stops the
  agent, updates devhome-pg, devhome-ci and then itself (Docker included,
  which restarts k3d and both containers), reboots if a package requires it,
  and otherwise starts the agent again and waits for it to register.
* **Origins** are read from `apt-cache policy` on every run
  (`/etc/apt/apt.conf.d/51mothertree-origins`), so a repo added later is
  followed from its first day.
* **Never moved by the daily run:** `tailscale` (pinned in
  `ansible/tasks/tailscale-apt.yml` and held; Renovate moves the pin with the
  sidecar images) and PostgreSQL majors above `pg_version` (apt pin -1).
* **Status:** `journalctl -t mt-updates`, `systemctl status mt-updates`; a
  skipped or failed day leaves the unit failed (`systemctl --failed`).
* **Run it now:** `sudo systemctl start mt-updates` (the guard still applies).
  Acceptance check: `sudo unattended-upgrade --dry-run -d` selects every
  package `apt list --upgradable` shows except `tailscale`.
