# Changelog

All notable changes to Mothertree will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Changed
- **Node.js 24 → 26** (Active LTS since 2026-10-28, supported to 2029-04).
  Node 24 is in maintenance until 2028-04.
  - Portals: admin-portal 0.9.64 and account-portal 0.11.71 are built on
    `node:26-alpine`.
  - calendar-automation runs on `node:26-alpine`.
  - The `files_linkeditor` build runs on `node:26.15.0-alpine`.
  - `dev-env` is `node:26-bookworm`.
  - The CI host's `node_major` is 26. It takes effect when
    `ci/ansible/playbook.yml` is re-run on the CI host, not on merge.
  - CONTRIBUTING's NodeSource setup lines and Dependabot's node-major ignore
    comment are updated.
  - Pre-flight on Node 26.15.0:
    - portal unit tests (131 and 166) and calendar-automation tests (22) pass;
    - no new deprecation warnings compared with Node 24;
    - both portal images build and start;
    - `files_linkeditor` builds.
- **keycloak-magic-link 0.94 → 0.102, signed by phasetwo's new key** (#845).
  - phasetwo rotated its release-signing key on 2026-11-20. The old key
    (`51E5BAA1…EB514AFD`) revoked itself that day as compromised ("exposed in
    public CI logs"). The new key `E4807551FD1AA57F0288882DBCC3366174BD7EF1`
    is named in p2-inc/keycloak-magic-link commit `db3c873c` (a verified
    commit, PR #242).
  - `ci/keys/phasetwo-bot.asc` now holds only the new key, and
    `magic-link-pin.sh` trusts only its fingerprint. The revoked key is gone,
    so `--fix` can no longer accept a jar it signed.
  - The 0.94 jar we ran was signed on 2026-10-27, before the revocation, and
    stayed pinned by SHA-256 throughout.
  - The Renovate hold below 0.95 is removed.
  - Upstream changes 0.95–0.102:
    - fixes an HTTP 500 for disabled users on Keycloak 26.8 (0.96);
    - passive (`prompt=none`) requests no longer send magic-link email or
      create users (0.101);
    - builds against Keycloak 26.8.2 (0.102);
    - opt-in options that are off by default: stateless login tokens and
      skipping the default flow;
    - Turnstile fixes. We don't use Turnstile.
- **Host reboots are held to one night a week.** `mt-updates` still installs
  updates every night on every host, but a reboot that a package needs now
  waits for `uu_reboot_day` (default `Tue`, the night between Monday and
  Tuesday, US Pacific). On other nights the pending reboot is only logged.
  The reboot flag stays set, so that night's run reboots for everything
  installed during the week.
  - A PostgreSQL minor release, or a needrestart service restart, still
    happens on the night the package installs.
  - New `scripts/tests/mt-updates-reboot-day.test.sh`.
- **`manage_infra` no longer needs a cluster for `--firewall` or `--ansible`.**
  - Without a kubeconfig, those phases now warn and carry on. They only used
    the cluster for two lookups that already had fallbacks.
  - `deploy_infra` and `create_env` still fail without one.
  - An env can now outlive its cluster. dev keeps only headscale-dev, the
    control server for devhome's tailnet.
- **The Headscale VM's log target can be set in infra config.** Set
  `headscale.loki_host` and `headscale.loki_internal_ip` to ship Vector's
  logs to another env's Loki. Setting only one of them fails. headscale-dev
  now ships to devhome's Loki.
- **coturn's external IP is written by Ansible.** `turnserver.conf` used to
  carry a literal `$(curl … icanhazip.com)` that a systemd `ExecStartPre` sed
  replaced on every start. That made each start depend on a third-party
  lookup and made every Ansible run report the file as changed. The play now
  renders `external-ip` from the inventory var `turn_public_ip`, which
  `manage_infra` sets from the Terraform output, and asserts that it is an
  IPv4 address. A second run now reports `changed=0`.
- **`cleanup-headscale-nodes` and `mail-stats` verify SSH host keys**
  (`StrictHostKeyChecking=accept-new`, was `no`).
- **Headscale VMs: Vector's Loki healthcheck is off.** The healthcheck hit a
  path that returns 404 on the Loki gateway, so Vector logged a failure on
  every start even though pushes worked.
- **TURN server on Ubuntu 24.04.** prod's TURN VM was rebuilt in place with
  a Linode rebuild, which keeps the instance, its public IP and its firewall,
  so DNS, Jitsi, Synapse and the deploy vaults are unchanged.
  - It joined the tailnet at first boot through cloud-init, using a
    single-use tagged key and the pinned Tailscale apt key. Ansible then
    configured it.
  - The coturn config is identical to the old server's.
  - `turn_server_image` now defaults to `linode/ubuntu24.04`, so the phase1
    plan does not try to replace the VM. Its comment explains why a future OS
    move should again be a rebuild plus this edit.
- **`manage_infra` verifies SSH host keys.** The Ansible phase used to set
  `ANSIBLE_HOST_KEY_CHECKING=False`. It now uses `StrictHostKeyChecking=accept-new`:
  - a new VM is still trusted the first time it is seen;
  - a changed key (a rebuilt VM, or someone in the middle) fails;
  - an operator's own `ANSIBLE_SSH_ARGS` still comes first.
- **Phase 3 of the update sweep: no more `curl | sh` installers, and every
  CI-host download verified.**
  - **Tailscale:** eight Ansible tasks (TURN, Headscale, PostgreSQL, the CI
    host, and the devhome box, periscope and PG) and the PostgreSQL
    cloud-init used to run `curl -fsSL https://tailscale.com/install.sh | sh`
    as root. They now share `ansible/tasks/tailscale-apt.yml`, which installs
    from Tailscale's signed apt repository.
    - The repository key is pinned by SHA-256 (fingerprint
      `2596A99EAAB33821893C0A79458CA832957F5868`). A rotated key makes the
      task fail instead of being trusted.
    - The install script did the same thing on Debian and Ubuntu, with the
      same keyring. On a host it set up, the tasks only rewrite the
      sources-list comment. Tested on Ubuntu 22.04 and 24.04, including a host
      set up by the script first.
  - **rclone** (Headscale backups): was `curl https://rclone.org/install.sh |
    bash`, which, because of `creates:`, never upgraded. It is now a pinned
    `.deb` checked against the release's `SHA256SUMS`, and Renovate moves the
    pin.
  - **Vector** (Headscale log shipping): `curl https://sh.vector.dev | bash`,
    which never upgraded, is now a pinned release (0.61.0) checked against
    its `SHA256SUMS`. The binary is installed to the same
    `/usr/local/bin/vector` and replaced only when the version differs.
    Renovate moves the pin.
  - The PostgreSQL cloud-init runs its Tailscale step in a subshell, so
    `set -eu` covers that step only. The key reaches the keyring path only
    after its checksum is verified. The rclone `.deb` is downloaded to
    `/root`, not `/tmp`.
  - **Woodpecker `.deb`s:** now checked against each release's
    `checksums.txt`, so a Renovate version bump still needs no hash edit.
  - **CI host Playwright system dependencies:** installed with the Playwright
    version locked in `e2e/package-lock.json`, not whatever `npx --yes
    playwright` resolves at the time.
- **Docs: the collaboration server no longer touches the S3 media bucket, and
  no longer connects as a superuser** (#851).
  - The 6.0 backfill covered every tenant: on both prod and devhome, no
    document has a legacy snapshot that was never migrated. So
    `SOFT_MIGRATION` is off and yhub's `LEGACY_S3_*` credentials (the
    backend's read-write keys) are gone.
  - The per-deploy backfill Job becomes `docs-legacy-check`. It is read-only
    and uses the backend's storage. It fails the deploy if a document still
    holds content only in its old `{id}/file` snapshot, because yhub would
    open that document empty.
  - yhub now connects as its own role, `<docs db>_yhub`:
    - the role is `NOSUPERUSER`, `NOCREATEDB` and `NOCREATEROLE`, and its
      password is kept in the `docs-yhub` Secret;
    - `docs-db-init` creates it, makes it the owner of the yhub database,
      and moves the existing tables to it one object at a time;
    - before this, yhub, which faces the internet, held the tenant role.
      That role is a superuser and owns the Docs database.
- **Docs (La Suite impress) 5.7.0 → 6.1.1.** 6.0 replaced the collaboration
  server and moved every document's content out of the S3 media bucket into
  it; the deploy does the upgrade end to end.
  - New `docs-yhub` deployment (`lasuite/impress-yhub`) holding the editor
    websocket (`wss://<docs>/collaboration/ws/v1/docs`). It runs with its own
    PostgreSQL database (`<docs db>_yhub`, created by `docs-db-init`, schema by
    the new `docs-yhub-init-db` Job on every deploy) and its own Redis,
    `yhub-redis`. That Redis uses `noeviction`: the backend's Redis runs
    allkeys-lru, which could evict updates that are not persisted yet.
  - The backend and yhub authenticate each other with RS256 JWTs. Each has
    its own key, generated once per tenant into `docs-secrets` and
    `docs-yhub`. `COLLABORATION_SERVER_SECRET` is gone.
  - The y-provider is now the conversion service only. The new
    `docs-yhub` ingress publishes just the browser routes (`ws`, `ydoc`,
    `activity`, `changeset`, `rollback`, `jwks`). The admin-only routes stay
    in-cluster, and the old `/collaboration/api/` rule to the backend is gone.
  - **Legacy content:** yhub seeds a document from its old S3 snapshot when
    the document is first opened (`SOFT_MIGRATION=true`). The new
    `docs-migrate-documents` Job backfills every document on each deploy and
    **fails the deploy** if any document is left unmigrated.
  - New `docs-celery` worker. 6.x relies on Celery for:
    - re-checking open editors when an access is revoked;
    - deletions in yhub;
    - mention and ask-for-access mails.

    Nothing consumed that queue before. The worker manifest is derived from
    the backend's, so its env cannot drift.
  - `NUM_PROXIES=1` (required by 6.1.1). The value comes from the
    controller's rendered nginx.conf: it forwards a single resolved client
    address, so this keeps the anonymous throttles keyed on the real client.
  - `save-status.js` is removed. It kept the old content-save PATCH alive on
    page unload, but content is now saved over the websocket.
  - `mt_patches` (invitation-email link) is re-verified against 6.1.1:
    - signatures are unchanged;
    - the startup self-test passes on the real image;
    - its notes now describe 6.0's `{defaults, **context}` merge.
  - New alerts `DocsCollaborationServerDown` (critical) and
    `DocsCeleryWorkerDown` (warning).
  - New e2e coverage:
    - `docs-collaboration.spec.ts` types into a document, checks the text
      server-side through `formatted-content` (backend → yhub → y-provider),
      then reloads;
    - `docs-health.spec.ts` checks the yhub JWKS, and checks that the
      admin-only routes are not published.
  - The `docs-yhub` ingress refuses any `/collaboration/` path that contains
    `..`, a backslash or an encoded `.`, `/` or `\`. nginx matches routes on
    the normalised path but forwards the raw URI, so without this an encoded
    path could reach an admin route through a published prefix. The ingress
    also sends `Cache-Control: no-store`, as the main Docs ingress does. The
    new pods mount no service-account token.
  - **Known breakage, follow-up issue:** the Nextcloud `files_linkeditor`
    DOCX → Docs conversion calls the y-provider with the static
    `Y_PROVIDER_API_KEY`. Since 6.0 the y-provider accepts only JWTs signed by
    the Docs backend, so that path now gets 401. The app is configured but not
    enabled on any tenant, and no test covers it.
  - Follow-up: once the backfill has covered every tenant, turn
    `SOFT_MIGRATION` off. That also drops yhub's read access to the media
    bucket, which currently reuses the backend's keys.
- **Phase 2 of the update sweep: pins no bot was moving.**
  - The Nextcloud OIDC config Job ran `bitnami/kubectl:latest` (unpinned, and
    Bitnami no longer publishes versioned free images). It now uses
    `alpine/k8s:1.37.2`, like the other kubectl Jobs, which Renovate keeps
    current, and runs as uid 1000 with no capabilities (alpine/k8s defaults
    to root).
  - Throwaway `kubectl run` pods: untagged `busybox` → `busybox:1.38`,
    `python:3.13-alpine` → `python:3.14.10-alpine3.24`, end-of-life
    `alpine:3.20` → `alpine:3.24.4` (`provision-smtp.js`); the CoreDNS probe
    `busybox:1.36` → `1.38`. A narrow Renovate pattern now covers these
    `--image=` pins too. `build-linkeditor.sh` moves off end-of-life
    `node:20-alpine` to `node:24.22.3-alpine`.
  - Own images rebuilt so their base layers pick up OS patches (the build
    skips tags that already exist): admin-portal 0.9.61, account-portal
    0.11.69, roundcube 0.3.10, perf 0.2.6. No code changes.
  - Removed the `docker-compose.yml` 404 stub and `apps/helmfile.yaml.bak2/3`;
    CLAUDE.md names the running Keycloak (26.8.2) and Postfix (5.2.1).
- **keycloak-magic-link 0.88 → 0.94** (#746). Keycloak runs 26.8.2, so the
  hold below 0.89 (builds against Keycloak 26.8) is gone. 0.89–0.94 bring the
  Keycloak 26.8 build, forwarding of the info message to the next
  authenticator, and no user creation for invalid email input. The jar's
  signature was verified against the pinned phasetwo key before re-pinning
  its SHA-256.
- **0.95 is held back** (#845): it is signed by a new PGP key that is not yet
  verified. Renovate now holds magic-link below 0.95 until it is (re-evaluate
  by 2026-12-09).
- **CI host toolchain brought current and actually pinned** (`ci/ansible/playbook.yml`).
  - Node.js 20 (end of life) → 24, kubectl 1.31.4 → 1.36.7, Terraform
    1.13.3 → 1.17.2, Helm 3 (unpinned `get-helm-3`) → 4.3.2, helmfile
    0.169.2 → 1.8.5, kustomize 5.6.0 → 5.8.3, yq 4.44.6 → 4.54.3, plugin-git
    2.9.3 → 2.12.1. Helm 4 and helmfile 1.8 match what operators already
    deploy prod with locally.
  - Every binary is now pinned by version and SHA-256. Before, `creates:` and
    `get_url` never replaced an existing file, so bumping a version in the
    playbook did nothing (kubectl sat at 1.31). Node uses `state: latest` on
    the switched repository, and the play asserts the resulting versions.
  - Takes effect when the playbook is next applied to the CI host (while CI
    is idle), not on merge.

### Added
- **Synthetic webmail login in the email probe.** Every 5 minutes the probe
  gets a Keycloak token (aud=stalwart) and logs in to Stalwart's IMAP on 993
  with XOAUTH2, exactly as Roundcube does, and exports
  `email_probe_oidc_login_*` metrics. New alerts: `EmailProbeOidcLoginFailing`
  (3 failures in a row, critical) and `EmailProbeOidcLoginStale`. Stalwart's
  health check and app-password logins stay green when OIDC discovery or the
  directory breaks, so nothing caught that before. The probe gets its own
  confidential Keycloak client (`email-probe-login`, password grant only, no
  browser flow, no service account) and a generated password on its Keycloak
  user; both live only in the `email-probe-secrets` Secret.
  `deploy-email-probe.sh` sets them up, verifies a token, and now rolls the
  probe whenever its script or secrets change.

### Removed
- **Stalwart 0.15 cleanup (#715), step 3 of 3.** Every environment now runs
  v1, so the 0.15 manifest (`apps/manifests/stalwart/stalwart.yaml.tpl`), its
  TOML route/tracing rendering and the master-user secret are gone. A tenant
  still on 0.15 keeps the master secret until its migration succeeds, so a
  failed migration can still bring 0.15 back. `deploy-stalwart.sh` now also
  refuses to run without the `allow-stalwart-mgmt-ingress` NetworkPolicy,
  which the config Job needs (prod lacked it before the cutover). The old
  databases are kept for now and dropped separately.

### Changed
- **Stalwart mail server 0.15.5 → v1.2.0 (#715), step 2 of 3.** 0.15 stopped
  getting fixes when 0.16 came out, and v1 changed the store layout again.
  - **Config as code.** v1 has no TOML: `config.json` names the database, and
    every other setting is a JMAP object in a plan rendered by
    `scripts/lib/stalwart-v1-plan.sh` and applied with `stalwart-cli` (a Job,
    through the new `stalwart-mgmt` Service). Re-applying changes nothing.
  - **Same behaviour as 0.15:** the same listeners and ports, the SES /
    smart-host / MX route, SES-side DKIM, private IP ranges allow-listed,
    inbound throttles off, and the same spam score overrides. Startup
    downloads (web admin UI, GeoIP) are off. Clustering goes through
    `stalwart-redis` as a restricted Redis ACL user.
  - **Keycloak login:** v1 validates tokens against the public issuer and
    requires `aud=stalwart` (the existing `stalwart-audience` mapper). The
    pod reaches the auth host through the internal ingress, and the deploy
    checks discovery on every pod, because a pod whose discovery failed at
    startup stays Ready while rejecting every Roundcube login.
  - **One-time migration**, run by `deploy-stalwart.sh` when a tenant is
    still on 0.15:
    1. Export from the running 0.15 with upstream's `migrate_v016.py`
       (pinned and hash-checked).
    2. Stop 0.15. Postfix queues inbound mail meanwhile.
    3. Copy its database to a scratch copy and import it with v0.16.27 in
       recovery mode.
    4. `stalwart-migrate` copies that into `stalwart_<tenant>_v1` and
       verifies every account.

    The 0.15 database is only ever read, and any failure before v1 starts
    brings 0.15 back. Job output is never printed (it holds the server's
    OAuth signing key), only a status line per step. Prod migrates only
    with `STALWART_MIGRATE_CONFIRM=yes`.
  - **All management calls use v1's JMAP API:** both portals
    (account-portal 0.11.68, admin-portal 0.9.59), provision-smtp,
    calendar-automation, the CI user scripts, the e2e helpers and ops
    scripts, through a shared helper `scripts/lib/stalwart-jmap.py`.
    Impersonation is now `<email>%admin` with the admin password; the
    separate master secret is gone.
  - **App passwords are generated by Stalwart** and shown once. **0.15 app
    passwords do not survive the migration:** device passwords must be
    recreated in the account portal. mailer@ and the email probe are
    re-issued automatically.
  - Renovate now updates Stalwart v1 normally. The migration-only images
    (0.16.27, cli 1.0.14, stalwart-migrate) stay pinned.

### Added
- **Groundwork for Stalwart v1 (#715), step 1 of 3. No change to the running
  mail server.**
  - `deploy-stalwart.sh` deploys a small Redis (`stalwart-redis`) in each
    tenant's mail namespace, for v1's cluster coordinator and shared in-memory
    store. It has its own password, separate from the admin-portal Redis,
    because Stalwart v1 stores the Redis URL in clear in its settings. A new
    NetworkPolicy, `allow-stalwart-redis-ingress`, lets only Stalwart pods
    reach it on 6379. The image is pinned to `redis:8.12.0-alpine`, and a
    failed read of its Secret fails the deploy instead of generating a new
    password.
  - The db-init Job also creates an empty `stalwart_<tenant>_v1` database. v1
    can't upgrade a 0.15/0.16 store in place, so the migration copies into this
    new database and never writes to the live one.

### Changed
- **Portals on connect-redis 11 (#834).** 11.0.0 has the same source and API
  as 10.0.0 but ships only an ES module, so both portals now load it with
  `await import('connect-redis')` in an async `createSessionStore()`, called
  from `start()` before `app.listen`. The session middleware keeps its place in
  the chain through a small wrapper that start() fills in before any request
  can arrive. `__tests__/deps-require.test.js` now loads ESM-only packages
  (listed in `ESM_ONLY`) with `import()` and fails if portal source still
  `require()`s one. The Dependabot hold on `connect-redis >=11` is lifted
  (account-portal 0.11.67, admin-portal 0.9.58).
- **Matrix sign-in goes through the Matrix Authentication Service** (#824,
  step 2 of 3), so Element X can sign in and QR-code login works. Synapse
  now delegates authentication to MAS (`matrix_authentication_service`; its
  Keycloak `oidc_providers` are gone) and advertises MSC4108. MAS serves the
  legacy `/login`, `/logout` and `/refresh` endpoints on the homeserver host.
  On the first deploy `deploy-mas.sh` migrates existing users, devices,
  access tokens and Keycloak links with `mas-cli syn2mas` (check, dry run,
  then the real run with Synapse stopped), recorded in a `mas-migration`
  ConfigMap. Prod refuses to migrate without `MAS_MIGRATE_CONFIRM=yes`.
  Users see a MAS "Continue" consent page when Element signs in.
- **The admin portal no longer pre-creates Matrix accounts**: MAS creates
  the account on the user's first sign-in. Pre-creation made `@<prefix>`
  accounts that never matched the `@<email>=40...` ID real sign-ins get.
- `apps/scripts/create-alertbot-user.sh` uses `mas-cli`. Synapse-era bot
  tokens were puppet tokens, which syn2mas does not migrate, so bots need a
  new token after the cutover.

### Fixed
- **account-portal crash-loop in prod (0.11.64)**: the Dependabot batch #831
  bumped `connect-redis` 10.0.0 → 11.0.0, which is ESM-only, so the portals'
  `require('connect-redis')` failed with `ERR_PACKAGE_PATH_NOT_EXPORTED`. The
  old pod kept serving, so users were unaffected (and #831's CI passed). Pinned
  back to 10.0.0 in both portals (account-portal 0.11.65, admin-portal 0.9.56;
  admin-portal never shipped 11.0.0), Dependabot now ignores `>=11` (#834,
  re-evaluate by 2027-02-23), and a new `__tests__/deps-require.test.js` in
  each portal requires every runtime dependency in a real `node` process, so
  an ESM-only bump fails the portal unit tests instead of prod.
- **CI health gate now covers tenant apps and runs again after e2e.** A tenant
  app whose new pod crash-loops while the old pod keeps serving passed both
  the dev deploy and e2e (account-portal 0.11.64 reached prod this way, #835).
  `scripts/infra-health-gate`:
  - takes `INFRA_GATE_TENANT`, and CI passes the leased tenant, so its app
    namespaces (`tn-<tenant>-<app>`, all but `llm`, which is excluded like
    `infra-llm`) are gated, not only `infra-*`. It exits 2 if that tenant has
    none, rather than checking infra only;
  - fails a Deployment that still has more pods than wanted (old pods left
    because the new ones never became available), plus StatefulSets that
    aren't ready or haven't finished updating;
  - runs once more as `workload-health-recheck` in `ci-release.yaml`, after
    e2e and before the lease is released, to catch pods that only fail later.

  The re-check adds one short step before `mothertree-build`; neither gate
  re-samples (up to 3 minutes) unless something is failing.
- `mt_apply` works under macOS's bash 3.2 (empty-array expansion under
  `set -u`), so deploy scripts that call other deploy scripts run locally.

### Added
- **Matrix Authentication Service (MAS), deployed inert** (#824, step 1 of 3).
  Element X can only sign in with a password or native OAuth 2.0, and Synapse
  offers neither (only the legacy Keycloak SSO redirect), so Element X login
  and QR-code login fail. `apps/deploy-mas.sh` (run by `deploy-matrix.sh`)
  now deploys MAS per tenant at `mas.<domain>`: its own `mas_<tenant>`
  database on the shared PostgreSQL VM via PgBouncer (new required tenant key
  `database.mas_db`), a `matrix-mas` Keycloak client as its only upstream (no
  local passwords), and a `mas-config` Secret whose generated secrets persist
  across deploys (or pin them under `mas:` in tenant secrets). MAS runs with
  `matrix.kind: synapse_read_only` and Synapse does not delegate to it yet, so
  nothing changes for users until the cutover.
- `manage_infra --ansible --limit=<vm>[,<vm>]` (`headscale`, `postgres`, `turn`)
  configures only the named VMs. It fails if a named VM has no IP in the
  terraform outputs (an empty inventory would "succeed" without doing anything)
  and is rejected alongside any other phase.

### Changed
- **devhome replaces the on-demand dev cluster and the Linode CI VM.** CI
  (Woodpecker) and the dev-class test cluster now run on one machine
  (`devhome/`, a k3s cluster behind a small public "periscope" node), and that
  CI also runs the prod deploys. The PR pipeline deploys to `devhome`
  (`MT_CI_DEV_ENV`), and `ensure-dev-cluster` only checks that its API answers.
  `build-deploy-vaults.sh` builds `devhome` + `prod` by default and ships a
  kubeconfig for every env.
- **prod-eu is fully retired.** The old nl-ams Headscale box, which relayed
  clients to the us-lax one after the move, is deleted along with its volume,
  firewall, backup bucket and Terraform workspace. `manage_infra` now refuses
  `-e prod-eu` outright (the `MT_ALLOW_PRODEU_PHASE1` override is gone), and the router script drops its
  `prod-eu` split-DNS case.
- **prod's Headscale moved from nl-ams to us-lax** (`headscale-prod`, prod Terraform
  workspace), keeping the `hs-prod-eu` hostname so no tailnet client had to log in
  again. `manage-dns.sh` now names the Headscale record after `headscale.domain`
  (it would otherwise have created an unused `hs-prod` record), and
  `deploy-tailscale-router.sh` no longer falls back to the prod-eu terraform
  outputs for the Headscale address.
- `manage_infra -e prod-eu` now refuses a phase1 apply or destroy unless
  `MT_ALLOW_PRODEU_PHASE1=1` is set: it would recreate the decommissioned
  cluster and rewrite the prod-eu outputs with the retired Headscale box's IP.
- **Ready for Keycloak 26.8.2's admin-API audience check (CVE-2026-19688).**
  From 26.8.2 the Admin REST API returns 401 for any service-account token
  whose client lacks the built-in `kc-admin-api` client scope. The upgrade
  creates that scope in every realm but attaches it to no client, which would
  break both portals (invites, recovery, guest registration) and the CI
  test-user scripts. `deploy_infra` now attaches it to `admin-portal` and
  `account-portal` in every realm right after the Keycloak rollout.
  `setup-admin-portal-client` attaches it for new tenants. Both read the
  scope back and fail if it is missing; on Keycloak older than 26.8.2 the step
  does nothing (`scripts/lib/keycloak-admin-scope.sh`).
- `deploy-admin-portal.sh` now fails the deploy when
  `setup-admin-portal-client` fails, instead of printing a warning and
  carrying on with broken portal clients.

### Fixed
- Jitsi: prod lost video calls for 16h (2026-11-09) after a deploy rolled
  Jicofo twice within a second; the overlapping pods shared the `focus` JID and
  the survivor was kicked with an XMPP conflict it never recovers from. Jicofo
  now uses `strategy: Recreate`, and `deploy-jitsi.sh` fails the deploy unless
  Jicofo reports an operational bridge (it used to only warn, and only after a
  restart).
- Alerting: critical alerts now also flip a dedicated healthchecks.io check
  (`healthchecks.critical_url`, required outside dev) so they page off-platform;
  email and Matrix both live on the monitored platform and paged nobody.
- **Postfix sees the real sender IP on inbound mail (port 25).** The
  NodeBalancer now sends PROXY v2 on port 25 like every other port (the
  `linode-loadbalancer-port-25` opt-out is gone), and the tcp-services `25`
  entry is `infra-mail/postfix:10025:PROXY:PROXY`: nginx decodes the header
  and passes the client address to Postfix's PROXY listener. Postfix logs, and
  any per-client limit or client check added later applies to, the actual
  sender instead of one nginx address. `deploy_infra` rewrites the entry
  before the Helm sync changes the NodeBalancer, so a sender caught in between
  gets a timeout that MTAs retry, never PROXY bytes parsed as an SMTP command.
  The old "PROXY hangs on port 25" note was nginx's 25 entry not decoding the
  header. devhome's HAProxy hops (`devhome_forward_tcp`) must send PROXY on 25
  too.
- **devhome now passes real client IPs.** The controller's only TCP peer there
  is the k3d gateway `172.28.0.1`, which was not in `proxy-real-ip-cidr`, so
  every request and mail session was logged as that address. The dev-class
  override trusts exactly that address.
- **Narrower real-IP trust list.** `proxy-real-ip-cidr` now trusts only the
  Cloudflare ranges and the NodeBalancer's backend range `192.168.255.0/24`
  (previously all of `10.0.0.0/8` and `192.168.0.0/16`). Since
  `externalTrafficPolicy: Local` the NodeBalancer is the only peer a census of
  prod's controller sockets found.
- **Real client IPs through the public ingress.** The ingress-nginx
  LoadBalancer Service used `externalTrafficPolicy: Cluster`, so kube-proxy
  SNATed some connections to the node's public IP. That address is not in
  `proxy-real-ip-cidr`, so nginx ignored the PROXY / `X-Forwarded-For` client
  address and used the node IP. It was measured on dev as 11/40 sessions,
  every one arriving from a node public IP, and in prod roughly half of real
  browser requests were logged with a node IP. The Service is now
  `externalTrafficPolicy: Local`: the NodeBalancer only sends to nodes running
  a controller and nothing is SNATed, so the TCP peer is always the
  NodeBalancer's private address. On dev, 40/40 sessions kept the real IP and
  HTTPS was unchanged. Cloudflare enforcement keys on the PROXY header address
  and is unaffected.
- Infra Postfix gained a PROXY-protocol listener on 10025 with port 25's
  restrictions. NetworkPolicy lets only ingress-nginx reach it, since it trusts
  the header's client address. It receives no traffic yet: a follow-up points
  the inbound MX path at it. The Postfix Deployment's leftover pre-PR-4
  OpenDKIM milter env (`POSTFIX_*milter*` → 127.0.0.1:8891) and its
  `postfix-ses-env` envFrom are removed. They logged a refused milter connect
  on every SMTP session.
- **Nextcloud app tarballs are now integrity-checked (#654).** Every app in
  `apps/manifests/nextcloud/app-versions.json` carries a `sha256`. The
  Nextcloud init container downloads over https only (redirects included),
  verifies the digest and only then extracts. A mismatch fails the pod
  immediately, without retries. `deploy-nextcloud.sh` refuses a manifest
  with a missing or malformed pin, and the weekly version check
  (`--update`) now downloads each newly selected release, checks it contains
  the app, and pins its sha256. Any failure leaves the manifest untouched.
  The legacy bare-version pin format and the app-store fallback for a
  missing manifest are gone: both produced unpinned downloads.
- **Infra Postfix no longer generates DKIM keys or runs rspamd.** The pod set
  `DKIM_AUTOGENERATE="false"`, but boky/postfix tests that variable with
  `[[ -n ... ]]`, so any value turns key generation **on**. With keys present,
  boky/postfix >= 5.2 starts rspamd (~290-425Mi). That is what OOM-killed
  Postfix 5.2.1 on Renovate #786 and forced the 448/640Mi bump in #790. The
  variable is gone. The pod is inbound-only and never signs: outbound DKIM is
  SES Easy DKIM. It runs at ~30-45Mi on both v5.1.0 and v5.2.1, so its memory
  goes to a 128Mi request (headroom so the only MX pod is not the first
  eviction target) and a 256Mi limit.
  `scripts/tests/postfix-dkim-autogenerate.test.sh` fails CI if the variable
  comes back.
- **The dev reaper no longer leaks a Cloud Firewall per recycle.** The
  cloud-firewall-controller creates a Linode firewall labelled
  `lke-<cluster_id>` for every cluster, and `destroy-dev-cluster.sh` never
  deleted it: 41 had piled up by 2026-11-04 and hit the account's firewall
  limit. A new Step 6 deletes any `lke-<id>` firewall whose cluster is not a
  live LKE cluster **and** that has no attached entities. It fails closed if
  the live-cluster or firewall list can't be read, the way the NodeBalancer
  sweep does. `--dry-run` lists the candidates. The selection rule lives in
  `scripts/lib/dev-orphans.sh` with unit tests.
- The public ingress controller now uses the supported `proxy-real-ip-cidr`
  key for its trusted-proxy list, drops the unused `real-ip-header`, and sends
  upstreams `X-Forwarded-For` as the single resolved client address.
- The internal ingress controller takes the client address from the TCP
  connection rather than forwarded headers, since nothing proxies in front of
  it. Dropped its `set-real-ip-from` setting, which is not an ingress-nginx key.
- **Headscale log shipping never reached Loki.** The Loki internal ingress the
  VMs' Vector agents push to was never applied (Vector got 404s), and its host
  template rendered `loki..<domain>` on prod. `deploy_infra` now applies it as
  `loki.<env label, "prod" for prod>.<infra domain>`, the same host
  `manage_infra` gives Vector.
- The Ansible phase now fails when Headscale is targeted without the pgBackRest S3
  credentials its backups reuse. The backup tasks used to be skipped silently,
  so the run finished green with no Headscale backups configured.
- **New Headscale VMs survive a reboot.** The cloud-init unit now sets
  `RuntimeDirectory=headscale` (`/run` is tmpfs, so the `ReadWritePaths` entry
  failed with 226/NAMESPACE after a reboot) and mounts the data volume by its
  `/dev/disk/by-id/` path with a UUID + `nofail` fstab entry instead of `/dev/sdc`.
- Headscale log shipping on prod pointed at `loki..<domain>` (the prod env DNS
  label is empty); it now uses the `prod` internal prefix.
- **Loki retention deleted nothing.** Since Loki 3.6 the compactor fails on any
  boltdb-shipper chunk that spans midnight (grafana/loki#23358), and one failed
  table aborts the whole run, so prod kept every log chunk since February. Loki
  now uses a TSDB (v13) index, which is not affected. Existing boltdb data is
  ignored (different table prefix) and has to be wiped by hand to reclaim the
  space. New `LokiRetentionNotRunning` alert fires when no retention run has
  completed for 6h.
- Failed `headscale-cleanup` Jobs now expire after 24h, so a one-off failure
  (e.g. Headscale down during a VM reboot) no longer keeps `KubeJobFailed`
  firing after later hourly runs succeed.

### Removed
- **Leftovers of the pre-MAS Matrix sign-in** (#824, step 3 of 3).
  - **Keycloak:** the `matrix-synapse` client is gone from the realm template, and `import-keycloak-realm.sh` now deletes it from existing realms. MAS signs in through its own `matrix-mas` client. `oidc.synapse_client_secret` is no longer read.
  - **Network policy:** `deploy-network-policies.sh` deletes the admin namespace's `allow-egress-to-matrix` policy instead of applying it, since the admin portal no longer calls the Synapse Admin API.
  - **Scripts:** removed `create-matrix-user.sh`, `test-matrix-oidc.sh` and the unreferenced rate-limit helpers under `apps/scripts/`. These assumed the Synapse shared-secret registration API or `oidc_providers`.
  - **Perf:** removed the k6 Matrix perf suite (`perf/k6/matrix`, `k6-matrix-load` Jobs, `test_matrix_login.sh`). It logged in with `m.login.password`, which Synapse hasn't offered since it moved to SSO. `provision_users.py` now only provisions Keycloak users, and `run_perf` accepts the `docs` suite only.
  - **Docs:** the secrets examples now point to `create-alertbot-user.sh` for the alertbot token.
- **The on-demand dev LKE cluster and the Linode CI VM.** Gone with them:
  `phase1-dev/` (cluster, VPC, heartbeat bucket), the idle reaper
  (`scripts/dev-reaper.sh`, its cron and env template), `dev-bringup.sh`,
  `dev-heartbeat.sh`, `destroy-dev-cluster.sh` and its orphan-sweep library,
  `dev-cert-cache.sh` (cached the dev wildcard cert across reaps),
  `dev-status.sh`, `ci/terraform/` and `ci/scripts/provision-ci.sh`. In
  `manage_infra`, `--phase1-dev-only` and `--destroy-cluster-only` now fail
  with an explanation. The CI playbook no longer installs awscli/linode-cli.
  The dev-class behaviour that devhome relies on (`mt_is_dev_class`, the dev
  vault password, `apps/environments/dev`) is unchanged.
- **The `prod-eu` environment (nl-ams) is decommissioned.** Its only tenant did
  not join, so its cluster, PostgreSQL and TURN VMs, buckets and DNS records
  were torn down. The `prod-eu` helmfile environment, its value overrides
  (`apps/environments/prod-eu/`) and the CI env lists (vault build, Vector
  validation) go with it. The Headscale VM that prod's tailnet runs on
  (`hs-prod-eu`) still lives in nl-ams and keeps its Terraform workspace until
  it is moved to us-lax; `deploy-tailscale-router.sh` still reads its address
  from the prod-eu terraform outputs until then.

### Security
- **Unattended security upgrades on the rest of devhome**: only the box itself
  had them (`host-base.yml`), so the devhome-ci and devhome-pg containers had
  security updates piling up, and the periscope (the env's only public host)
  had no update policy in Ansible at all. New shared task file
  `devhome/ansible/tasks/unattended-upgrades.yml`, imported by
  `ci/ansible/playbook.yml`, `devhome/ansible/pg-prepare.yml` and
  `devhome/ansible/periscope.yml`, installs daily updates from Ubuntu's
  security pockets only. Docker, Woodpecker and PGDG are left alone, so the
  CI server and PostgreSQL are not restarted by these upgrades. The containers
  never reboot: they share the box's kernel, which the box's own reboot
  covers, but a long-running process there (PostgreSQL) keeps an old
  libssl/libc mapped until it is restarted. The periscope also follows the
  Tailscale repo (tailscaled is its path into the box) and reboots at
  11:45 UTC when an upgrade needs it, so a patched kernel is actually loaded.
- **Keycloak 26.7.3 → 26.7.4** (`apps/values/keycloak-codecentric.yaml`), a security
  release closing six CVEs. Two are **unauthenticated DoS against public
  endpoints** — CVE-2026-79651 (locale-cache OOM) and CVE-2026-18212 (SAML
  DEFLATE memory leak) — and CVE-2026-17526 (7.2) lets an impersonation role
  escalate to realm admin. CVE-2026-74909 (8.1) is a policy-enforcer path
  bypass, an incomplete-fix follow-up. CVE-2026-90997 is MySQL/MariaDB-only and
  does not apply here. Rolling upgrade is supported: all 174 Liquibase changelog
  files are byte-identical to 26.7.3, so there is no migration to serialise and
  the scale-to-1 dance that minor/major upgrades need does not apply. The diff
  does move Quarkus to 3.33.3.2 and three `model/jpa` providers, so watch the
  first pod's datasource logs.


### Added
- **Guests reach files through the links owners actually share** (#718). An owner
  who email-shares a document and then sends the link from their browser tab or
  the sidebar's "Internal link" used to send the guest to a dead end: an email
  share is bound to its token, and `files_sharing`'s `MountProvider` never mounts
  TYPE_EMAIL shares, so `/f/<fileid>` and `/apps/files/files/<fileid>` resolved to
  "not found" even after the guest signed in. `guest_bridge` now registers a
  global middleware that redirects a signed-in user to `/s/<token>` when they
  cannot see the file id themselves, an email share on it (or on a folder holding
  it) is addressed to their uid, and the share manager still accepts the token.
  Because the guest lands on the very share the owner controls, permissions,
  expiry, password and revocation behave exactly as they do for the invite link,
  and a revoked or expired share falls straight back to stock behaviour. Expired
  shares are filtered out in SQL rather than handed to the share manager, which
  rejects one by deleting it (bar the unsteerable case of a share expiring during
  the request itself) — cascading to child shares, share events and reshare
  promotion. Those rows are condemned either way (the expiry cron and any visit to
  `/s/<token>` do the same), but a files view should not be the trigger, the less
  so because the controllers it guards are `NoCSRFRequired`. Only the
  caller's own shares are ever considered, so nobody can probe for other people's.
  Verified against a real Nextcloud 32.0.15 for both entry points, folder-held
  files, revoked and expired shares, mixed-case recipients, and non-recipients
  (unchanged). Guests still do not see the file under "Shared with me" — that is
  #720. New e2e: `e2e/tests/smoke/nextcloud-guest-internal-link.spec.ts`.

- `calendar-automation-tests` step in `.woodpecker/validate.yaml`. The
  17-assertion `node --test server.test.js` suite in `apps/calendar-automation`
  had no CI step at all — its only coverage was e2e — so a broken unit test
  would only have surfaced when someone ran it by hand. The step has the same
  shape as `account-portal-tests` (`npm ci --ignore-scripts && npm test` after
  `npm-check`, in its own directory so it can run alongside the portal steps).
  It runs on the CI host's Node (20 today, tracked in #686) and passes there
  too: the suite is source-inspection over `server.js` and imports only Node
  builtins, so it does not depend on `require(esm)`.

### Fixed
- **Headscale and PostgreSQL VMs now come back after a reboot.** The first
  Linode security-patch reboots (2026-10-27) exposed two latent bugs. The
  Headscale unit listed `/var/run/headscale` in `ReadWritePaths` under
  `ProtectSystem=strict`, but that directory was created once by Ansible and
  `/run` is tmpfs — after reboot the unit failed `226/NAMESPACE` forever, taking
  down the tailnet control plane and embedded DERP relay. The unit now uses
  `RuntimeDirectory=headscale`. The PostgreSQL cloud-init mounted whatever disk
  was `/dev/sdc` and wrote a `/dev/sdc … defaults` fstab line; a failed mount
  dropped the VM into emergency mode (no sshd, no tailscaled). Cloud-init now
  waits for the instance's own volume by its `/dev/disk/by-id/` path and writes
  the fstab entry by UUID with `nofail`. Ansible enforces the same line on
  existing hosts and refuses to proceed unless `/mnt/pgdata` is a mounted
  filesystem, so the data directory can no longer silently land on the root
  disk; a `RequiresMountsFor=/mnt/pgdata` drop-in on `postgresql@.service`
  keeps PostgreSQL from starting if the volume is missing. Also fixes the `headscale-cleanup` CronJob's `bad number` error on runs
  with nothing to delete (`grep -c` prints `0` *and* exits 1).
- **Loki now actually enforces its 7-day log retention.** `apps/loki-manual.yaml`
  set retention only under `table_manager`, which on a boltdb-shipper store
  deletes nothing. The compactor ran with `retention_enabled: false` and an
  unlimited `retention_period`, so every chunk ever written stayed on disk: the
  prod Loki PVC grew ~25 MiB/day since it was created and reached the
  `LokiStorageHigh` 80% threshold. Retention now runs in the compactor
  (`retention_enabled: true`, `delete_request_store: filesystem`,
  `limits_config.retention_period: 168h`). The first run removes all chunks older
  than 7 days. `deletion_mode: disabled` keeps the compactor's delete API off,
  because Loki runs with `auth_enabled: false`. `deploy_infra` now applies the Loki manifest through `mt_apply`
  and restarts the StatefulSet when it changes, because Loki reads its config
  only at startup and the old plain `kubectl apply` would have left the running
  pod on the old config.
- **Passkey registration works on older Safari, and guests get an email fallback
  when it fails.** `webauthn-register.ftl` passed Keycloak's `"not specified"`
  policy placeholder straight into `navigator.credentials.create()` as
  `attestation: "not specified"`. Chromium ignores unknown enum values, but WebKit
  treated these members as strict enums until late 2025 and rejected the call with
  a bare `TypeError: Type error` before any prompt: a guest on Safari 15.3 could
  not register. The page now leaves every unset member out, as Keycloak's own
  `webauthnRegister.js` does. Guests also never had the "sign in with an email
  link instead" option: it needs the `mt-setup-info` cookie set by `/beginSetup`,
  and only invited members' setup emails went through it. The account portal now
  stores a `beginSetupToken` on a guest before sending the setup email,
  `executeActions.ftl` routes a guest's passkey-setup link through `/beginSetup`,
  and a failed registration offers email sign-in on the page instead of posting
  the error to Keycloak's dead-end error page. A guest who switches lands back on
  the shared file or doc, not the account portal home. The plain-text setup email
  no longer HTML-escapes `&` inside `/beginSetup` links. New hermetic theme spec
  `e2e/keycloak-theme/webauthn-register-options.spec.ts` checks the options the
  page hands to the browser (Chromium cannot reproduce the WebKit rejection).
- **Renovate magic-link bumps no longer crash-loop Keycloak on dev.** Renovate
  bumps `ML_VERSION` in `apps/values/keycloak-codecentric.yaml` but cannot update
  `ML_SHA256`: hosted Renovate has no file digest for Maven and runs no
  `postUpgradeTasks`. The weekly batch (#744, 0.82 → 0.88) deployed a stale hash
  to the shared dev cluster. The init container refused the jar, the Keycloak
  StatefulSet then never replaced the non-Ready pod, and every pipeline timed out
  in `deploy-dev-prep` (#2385–#2387), which also kept #743 off prod.
  - New `ci/scripts/magic-link-pin.sh`.
    - `--check` runs as the `magic-link-pin` validate step on every pipeline. It
      downloads the pinned jar, cross-checks it against Maven Central's `.sha1`,
      and fails before anything is deployed if `ML_SHA256` is stale.
    - `--fix` verifies the release's PGP signature against phasetwo's key
      (committed as `ci/keys/phasetwo-bot.asc`, fingerprint
      `51E5BAA1B195629172C33395BC6B4EADEB514AFD`) and rewrites the hash.
  - New `.github/workflows/magic-link-pin.yml` runs `--fix` on every push to
    `renovate/**`, using the script and key from the default branch, and commits
    the re-pin as github-actions[bot]. `renovate.json5` lists that author in
    `gitIgnoredAuthors`, so Renovate keeps managing the branch.
  - magic-link is held below 0.89 until Keycloak 26.8 (#746): 0.89 is built
    against Keycloak 26.8.0.
  - Unit tests: `scripts/tests/magic-link-pin.test.sh` (offline, throwaway
    signing key).
- **Nextcloud app store version bumps now roll every pod** (#740 follow-up).
  Pods download `calendar`, `user_oidc`, `richdocuments`, `external`,
  `notify_push` and `integration_google` from the `nextcloud-appstore-urls`
  ConfigMap only when they start, and nothing in the chart referenced it. After
  #740 (calendar 6.5.4 → 6.6.1) the running pods kept 6.5.4; days later an HPA
  scale-up created one pod with 6.6.1, its before-starting hook ran `occ upgrade`,
  and the remaining old pod failed readiness (`calendar version mismatch:
  disk=6.5.4 db=6.6.1`), leaving prod Nextcloud on one of two pods.
  `apps/deploy-nextcloud.sh` now hashes the live ConfigMap's `app-urls` after
  writing it and exports `NEXTCLOUD_APP_VERSIONS_HASH`, rendered by
  `apps/values/nextcloud.yaml.gotmpl` as a `mothertree.org/app-versions-hash` pod
  annotation, so helmfile rolls the Deployment in the same sync that changes the
  versions. Same mechanism as `NEXTCLOUD_CUSTOM_APPS_HASH`; `requiredEnv`, with
  placeholders in `ci/scripts/lib/helmfile-lint-env.sh` and `scripts/destroy_env`.
  The first deploy after this change rolls Nextcloud in every tenant once (new
  annotation).
- **Custom Nextcloud app changes now reach running pods** (#718).
  `apps/deploy-nextcloud.sh` repackages `files_linkeditor`, `jitsi_calendar` and
  `guest_bridge` into the `nextcloud-custom-apps` ConfigMap on every deploy, but
  nothing in the chart references it: the `seed-identity` init container only
  unpacks it when a pod is created, so a deploy that changed app code left the
  running pods on the old code until something else happened to change the pod
  template. In production the pods were four hours older than the ConfigMap. The
  deploy now hashes the staged app tree — paths and bytes, plus symlink targets
  and the executable bit, all of which `rsync -a` preserves and `tar` ships — and
  exports it as `NEXTCLOUD_CUSTOM_APPS_HASH`, which
  `apps/values/nextcloud.yaml.gotmpl` renders into a
  `mothertree.org/custom-apps-hash` pod annotation. Same mechanism as
  `KEYCLOAK_THEME_HASH` for the Keycloak theme: helmfile rolls the Deployment
  exactly when app content changed, atomically with the deploy, and a deploy that
  dies after the ConfigMap is written is healed by the next sync rather than
  recorded as done. It is a `requiredEnv`, so a manual
  `helmfile -l name=nextcloud sync` fails rather than rendering an empty
  annotation; `ci/scripts/lib/helmfile-lint-env.sh` carries the lint stub. The
  hash is taken from the staged tree, not the tarball, whose gzip header embeds a
  timestamp and would roll Nextcloud on every deploy.

### Removed
- `apps/calendar-automation/Dockerfile` (#674). It was never built:
  `ci/scripts/build-image.sh` knows only admin-portal, account-portal,
  roundcube and perf, nothing else in the repo referenced it, and the service
  actually runs on the stock `node` image declared in
  `apps/manifests/calendar-automation/deployment.yaml.tpl` with its code
  mounted from a ConfigMap. Keeping it meant two runtime definitions that could
  drift (and Renovate's `dockerfile` manager offering a second, meaningless
  bump for it). One runtime definition, not two. Its companion
  `apps/calendar-automation/.dockerignore` goes with it — nothing else read it.

### Changed
- **`KubeCPUOvercommit` relaxed** (`apps/values/prometheus.yaml`). The chart rule
  fires after 10m whenever CPU requests exceed what is left after losing the
  largest node. On 3×4-CPU autoscaled clusters that tripped on 0.3–0.85 cores of
  requests at ~10% real CPU use, after a node recycle left the autoscaler at 3
  nodes. That case doesn't need an alert, because the cluster autoscaler adds a
  node when a node loss leaves pods Pending. The replacement fires the N-1 check
  only when the shortfall exceeds 25% of the largest node's allocatable CPU. It
  also keeps a no-margin check for requests exceeding total allocatable, and
  waits `for: 1h`.
- **Jitsi stable-11031 → stable-11248, with in-place ICE restart enabled**
  (`apps/manifests/jitsi/`). When a participant's media connection fails, for
  example on a Wi-Fi ↔ cellular switch, the client now asks the bridge for
  fresh ICE credentials on the existing session (make-before-break) instead of
  tearing the session down and being re-invited. DTLS, SSRCs and session state
  survive, and the client falls back to the old full restart after 15 s.
  `ENABLE_ICE_RESTART_ON_NETWORK_CHANGE` also lets the native apps restart ICE
  as soon as the OS reports a network change. Browsers still need about 15 s to
  declare the connection failed, so this shortens but does not remove the gap.
  Upstream changes that needed manifest work:
  - Images moved from Docker Hub to **`ghcr.io/jitsi/*`**. Docker Hub stopped at
    stable-11031, which is why Renovate never offered this bump; `renovate.json5`
    now tracks the GHCR names and accepts `stable-NNNNN-N` re-releases.
  - Containers are **rootless** (uid/gid 1000). They now run with
    `runAsNonRoot`, numeric ids and no added capabilities, and each gets a
    writable `/run` emptyDir. JVB also gets one at `/config` for
    `custom-jvb.conf`. Kubernetes creates emptyDirs world-writable without the
    sticky bit, which rootless s6-overlay rejects, so every container sets
    `S6_YES_I_WANT_A_WORLD_WRITABLE_RUN_BECAUSE_KUBERNETES=1` (as the
    jitsi-contrib/jitsi-helm chart does).
  - Web listens on **8000** instead of 80. The Service uses a named
    `targetPort`, so old and new pods are both reachable mid-rollout.
  - Rendered web config moved to `/run/web/config`. The custom `meet.conf`
    template follows, and its colibri-websocket blocks are dropped (removed
    upstream; we had them disabled).
  - Prosody data moved from `/config/data` to `/var/lib/prosody`.

  The prod deploy restarts Prosody, which ends calls in progress.
- **La Suite Docs (impress) 4.4.0 → 5.6.1** (`docs/backend-deployment.yaml`,
  `docs/migrations-job.yaml`, `docs/frontend-deployment.yaml.tpl`,
  `docs/y-provider-deployment.yaml`; tracking issue #606). This is a **schema
  one-way door**: the `docs-migrations` Job applies core migrations 0028–0033
  per tenant, and 0030 adds a NOT NULL `is_first_connection` column to the
  user table, so a plain image-pin revert afterwards 500s every new login
  (4.4.0 inserts users without that column). 0028 and 0032 also drop data
  (templates, link-trace masking). **Rollback is forward-only**: take a
  `pg_dump` of every `docs_<tenant>` database before merging; to go back,
  either restore the dump, or — with the 5.x image still running — run
  `python manage.py migrate core 0027` in a backend pod and only then revert
  the pins. The deploy pipeline does not dump automatically.
- **Docs customizations rewritten to fail closed** (`docs/mt_settings.py`,
  `docs/mt_patches/`, ConfigMap `docs-mt-python`). Until now the backend
  container regex-edited `impress/settings.py` at start-up (MediaMiddleware +
  Linode storage backend) and `docs/patch_invitation.py` string-matched
  `core/models.py` to redirect invitation emails to the account portal's
  guest landing. Both failed *open*: on 4.8.x the invitation patch printed a
  WARNING, exited 0, and shipped the plain document link (#606). Now
  `DJANGO_SETTINGS_MODULE=mt_settings` loads a django-configurations subclass
  of upstream `Production` that prepends the middleware, swaps the default
  storage backend and appends the `mt_patches` app; that app's
  `AppConfig.ready()` wraps `Document.send_invitation_email` /
  `Document.send_email` (exact `inspect.signature` match required), pins the
  guest-landing `link` through upstream's `context.update`, and runs a
  send-path self-test with `send_mail` captured before the first request.
  Any drift — a renamed method, a refactor that stops honouring the context,
  a missing `ACCOUNT_PORTAL_URL` or `DJANGO_EMAIL_URL_APP` — raises at
  start-up, the gunicorn worker does not boot and the pod never becomes
  Ready, instead of silently sending the wrong link. Exactly one
  `[mt_patches] ok` line is logged per worker. The `pip install boto3` at
  container start is gone (the 5.x image is `uv`-built with boto3 in
  `/app/.venv`; the old line targeted the wrong interpreter), as is the
  `Site` domain hack in `apps/deploy-docs.sh`: email links now come from
  `DJANGO_EMAIL_URL_APP` (docs-config), the setting upstream added in 4.5.
  `docs/storage_backends.py` is deleted: it was an unreferenced duplicate of
  the copy inside `docs/storage-backends-configmap.yaml` (the only one ever
  mounted) that still carried a runtime `pip install boto3==1.35.99` attempt.
  With no in-place patching left, the backend Deployment and the migrations
  Job **no longer run as root**: both now run as the image's own user
  (`runAsNonRoot`, `runAsUser: 1001`, `runAsGroup: 127`,
  `allowPrivilegeEscalation: false`), and gunicorn gets `--no-control-socket`
  because gunicorn 26 would otherwise try to create `$HOME/.gunicorn` (HOME is
  `/` for that user). The `mt_patches` files are two `subPath` mounts, so an
  in-place ConfigMap edit cannot reach a running container; it is picked up on
  the next container restart or rollout. Both workloads also carry the Pod
  Security "restricted" fields the repo already uses elsewhere
  (`seccompProfile: RuntimeDefault`, `capabilities.drop: [ALL]`) and a
  read-only root filesystem with an `emptyDir` at `/tmp` for gunicorn's
  worker heartbeat files (proved locally with `docker run --read-only`).
- **Docs frontend web root moved to `/app`** (impress 4.8, nginx-unprivileged
  image with its own entrypoint): the `save-status.js` and
  `logo-email.png` ConfigMap mounts now land at `/app/static` and
  `/app/email-assets`, which do not exist in the image and so shadow nothing;
  the explicit `command:` override is dropped in favour of the image's
  entrypoint. `e2e/tests/smoke/docs-health.spec.ts` gains a
  `/static/save-status.js` 200 assertion next to the existing logo check, so
  a future root move cannot 404 either asset silently again.
- **PostgreSQL client images 17 → 18, client pods only** (#684). Every
  throwaway `psql` pod the deploy and CI scripts spin up now runs
  `postgres:18-alpine`: the Nextcloud probe Job image (`MT_NC_PROBE_IMAGE` in
  `scripts/lib/nextcloud-db.sh`), `mt_psql` and `mt_pgbouncer_verify_db` in
  `scripts/lib/common.sh` (the latter was still on 15), the Roundcube/PgBouncer
  introspection pods in `ci/scripts/ci-e2e-diagnostics.sh` (15) and the
  tenant-DB list/drop pods in `scripts/destroy-dev-cluster.sh` (16). The
  PostgreSQL VMs stay on **17** — the server upgrade is a separate, operator-run
  job (#685). A newer client against an older server is the supported direction,
  and psql 18 changes nothing in the flags these scripts use (`-c`, `-tAc`,
  `--csv`, `ON_ERROR_STOP`); PgBouncer is protocol-agnostic in between.
  `-alpine` because the pull is smaller on the memory-tight dev pool; the
  db-init Job manifests keep the `postgres:18` tags they already had.

  **Why three of them were behind at all**: Renovate only saw `image:` lines in
  manifests/values plus the `MT_NC_PROBE_IMAGE` constant. The `kubectl run
  --image=` pins in `scripts/lib/common.sh`, `scripts/destroy-dev-cluster.sh`
  and `ci/scripts/ci-e2e-diagnostics.sh` sat in files outside the image
  manager's `managerFilePatterns`, in a form no matchString recognised — so they
  drifted to 15 and 16 while the dashboard reported a single "postgres 17 → 18"
  item. The image custom manager in `renovate.json5` now covers those three
  files and has a matchString for the `--image=postgres:<tag>-alpine` form
  (narrow on purpose: literal `postgres`, `-alpine` suffix required, RE2-safe),
  so the next major surfaces once, in one place.

  **Terraform `postgres_version` default 16 → 17**: the variable in `phase1`
  and `modules/postgres-server` only feeds cloud-init on a PostgreSQL VM's
  first boot, and the instance ignores later metadata changes, so this is inert
  for every existing environment. But a freshly provisioned VM would have been
  initialised on 16 before Ansible — which manages the running major from the
  private infra config and defaults to 17 — took over. The default now matches
  Ansible's.
- Node.js runtime 22 → 24 LTS for the admin portal, the account portal and
  calendar-automation (#674, #404, #65). Both portal `Dockerfile`s move to
  `node:24-alpine`; calendar-automation's real runtime is the stock image in
  `apps/manifests/calendar-automation/deployment.yaml.tpl` (the `npm-install`
  init container and the main container), and its `engines.node` is now
  `>=22.12` — the first release with unflagged `require(esm)`, which
  `require('imapflow')` / `require('ical.js')` from CommonJS already rely on,
  so the interop the old Dependabot comment feared was already load-bearing and
  green on 22. Pre-flight on `node:24-alpine` (Node 24.21.0, npm 11.19.0,
  Alpine 3.24.1 — the same Alpine minor as `node:22-alpine`, so the
  musl/OpenSSL layer does not move): admin portal 105/105 Jest tests, account
  portal 133/133, calendar-automation 17/17; `npm run build:css` and
  `npm prune --production` clean in both portals; `require()` of
  `connect-redis`, `nodemailer`, `express-rate-limit` and `openid-client`
  resolves from CommonJS before and after the prune; calendar-automation's
  `server.js` passes `node --check`, its ESM deps resolve, and starting it
  without config exits with the expected
  `[FATAL] Required environment variable IMAP_HOST` (env validation, not an
  import error). No new `DeprecationWarning` / `ExperimentalWarning`: the only
  runtime warning is calendar-automation's pre-existing
  `MODULE_TYPELESS_PACKAGE_JSON` on `server.test.js`, identical on Node 20 and
  24. Its lockfile has no native or install-script packages, which corrects the
  tier-2 note below that held calendar-automation back on 22 because of "native
  dependencies". 24 rather than 26: 24 is Active LTS today (Maintenance from
  2026-10-20, EOL 2028-04-30) while 26 is not LTS until 2026-10-28, and the
  surface is identical, so 24 → 26 later is the same one-token change; 22 is
  EOL 2027-04-30. The Dependabot `semver-major` ignore for `node` on both
  portal Dockerfiles stays — it is what keeps 25/26 from arriving unreviewed —
  but its comment is corrected: the 20→25 breakage it cited was openid-client
  5→6 and the connect-redis export shape (#404), not Node. The first prod
  deploy rolls the two portals (new image tags) and calendar-automation (image
  change in the Deployment spec) once. `CONTRIBUTING.md`'s workstation setup
  now installs Node.js 24 LTS from NodeSource to match; the CI VM itself is
  still on 20 and is tracked separately in #686.
- **Reflector propagation gate** (#673). Each tenant's wildcard TLS Secret is
  issued once by cert-manager and copied by the `emberstack/reflector` controller
  into every namespace that serves it — every per-tenant ingress, Stalwart's
  required volume, Keycloak's auth ingress in `infra-auth`. The copies are
  ordinary Secrets that persist with or without the controller, so a dead or
  wedged reflector was invisible: every deploy stayed green, and only when the
  source renewed would the consumers keep the stale copy — an expired
  certificate weeks later, noticed at best by `IngressCertExpiringSoon` 14 days
  ahead and only where alert delivery works. Nothing in the deploy path proved
  the controller was propagating.

  The controller's own sync rule is an exact equality — a mirror is rewritten
  iff its `reflector.v1.k8s.emberstack.com/reflected-version` annotation differs
  from the source's `metadata.resourceVersion` (unchanged between the chart
  versions we run) — so "in sync" needs no hashing. New in `scripts/lib/common.sh`:
  `mt_wait_for_reflection` (every listed namespace must hold the Secret with a
  matching `reflected-version`; on timeout it names each lagging namespace with
  its stale version or MISSING and the source version) and `mt_reflector_canary`
  (applies a `reflector-canary` Secret with a fresh stamp and requires the
  mirror to carry the same version *and* stamp — proof the controller is
  propagating right now, not just that old copies exist). Only Secret metadata
  is ever read; Secret data never enters a variable or a log line.
  - `deploy_infra` runs the canary right after the system DaemonSet gate
    (`infra-cert-manager` → `infra-auth`, which exists on a cold start) and
    fails closed with the fix named.
  - `create_env` waits for `wildcard-tls-<tenant>` to be mirrored in sync into
    every namespace in its reflector annotation once the certificate wait is
    over; a lagging or missing mirror aborts the deploy. When the source Secret
    itself does not exist yet (a slow first issuance — cert-manager's latency,
    already warned about loudly above) the gate is skipped with a warning, so
    the pre-existing warn-and-continue for brand-new tenants is preserved.
  - `ci/scripts/ci-create-test-users.sh` replaces its warn-only "reflected
    secret present" check with the same in-sync wait, fail closed.
  - New `scripts/verify-reflector -e <env> [-t <tenant>] [--passive]`: the canary
    plus the in-sync check of every auto-reflected source in the cluster (or one
    tenant's), with the target list taken from the source's own annotation, so
    only a kubeconfig is needed. A `*-namespaces-selector` annotation or an empty
    namespace list is a failure — the controller reflects into the listed
    namespaces *or* any matching a selector, so a selector silently widens where
    the private key is copied (the certificate templates now carry a comment
    forbidding it). `scripts/check-health` runs it with `--passive`, so a health
    check never writes a Secret.
  - Unit test `scripts/lib/tests/mt-wait-for-reflection.test.sh` (fake kubectl,
    no cluster) covers in-sync, lagging, missing, unannotated, unreadable,
    source-missing, catch-up mid-wait, renewal mid-wait, and the canary paths.

### Changed
- `emberstack/reflector` chart 7.1.288 → 10.0.65 (there is no 8.x; 9.x moved to
  .NET 9, 10.x to .NET 10 and the ES.FX "Ignite" framework). Diffing the chart's
  own values and the rendered manifests between the two versions: the image
  becomes the fully qualified `docker.io/emberstack/kubernetes-reflector`, the
  container runs with `readOnlyRootFilesystem: true`, the health probes move
  from `/healthz` on port 25080 to `/health/live` and `/health/ready` on port
  **8080** (the `healthcheck:` values key is gone), and the TLS-verify env var is
  renamed; RBAC is byte-identical, there are no CRDs, and the same four objects
  are rendered. Nothing in this repo referenced port 25080. The reflection
  annotations and the sync rule the new gate relies on are unchanged, and the
  gate was landed first on the old chart so it is proven against a known-good
  controller; the pin is a separate, independently revertable commit. New
  `apps/values/reflector.yaml` sets only the qualified image repository and
  resources (50m/64Mi requests; 200m CPU and a deliberately roomy 512Mi memory
  limit, because the controller caches every watched Secret and ConfigMap
  cluster-wide and an OOM loop between deploys would be the very failure mode
  above). The canary stamp carries 64 random bits so a stale or forged mirror
  can never match by accident, and the metadata reader refuses `.data` on any
  Secret but the canary. The first deploy
  replaces the reflector pod once; the canary then proves the new controller
  propagates before anything else is deployed.
- **kube-prometheus-stack 58.7.2 → 91.4.0** (33 chart majors; prometheus-operator
  v0.73.2 → v0.94.0, Prometheus 2.52 → 3.14, Alertmanager 0.27 → 0.34, Grafana
  10.4 → 13.2, kube-state-metrics 2.12 → 2.20, node-exporter 1.8 → 1.12). One
  shot rather than staged: no intermediate major needs a state migration, CRD
  changes are cumulative, and every stage would have cost a full dev + prod
  cycle. Rendered against our committed values for dev and prod, the Prometheus
  and Alertmanager objects keep their names, storage specs and (prod) the SES
  credentials mount, so the StatefulSets and PVCs are untouched; the Grafana
  Deployment, its admin Secret, the dashboard/datasource sidecars, all three
  ingresses and every one of our rule groups, ServiceMonitors and Probes
  render as before. Two things do change shape: the chart now renders each
  `additionalPrometheusRulesMap` entry as its own `PrometheusRule` (58 wrapped
  them in one `List`), and the chart's own Grafana test pod and the PSP-era
  Grafana Role/RoleBinding are gone.

  **Why the CRD step below is the real content of this change.** Helm installs
  a chart's CRDs once, on first install, and never upgrades them — and nothing
  in the repo re-applied them since. Every operator bump between 58 and 91
  shipped new CRD schemas; against the frozen ones, fields the new operator
  reads are silently pruned on write. `deploy_infra` now server-side applies
  the CRD set of the pinned chart's operator immediately before the
  tier=system `helmfile sync` (`scripts/lib/prometheus-crds.sh`,
  `mt_apply_prometheus_crds`). The CRDs come from the chart artifact itself:
  the step `helm pull`s the pinned version (`helmfile.yaml.gotmpl` `version:`)
  and applies `charts/crds/crds/crd-<kind>.yaml` from it — the upstream
  operator files, shipped inside the chart — so the CRDs are bound to the
  exact artifact helm is about to install, with no operator-tag indirection,
  no second host to trust and no checksum to maintain. A Renovate bump of the
  chart line is the only edit. The pull and every one of the ten expected
  CRD files are validated before the first apply (a missing or extra kind, or
  a file that is not the CRD it should be, aborts with the cluster untouched
  and helmfile never runs), and the step prints the chart's operator version
  plus the `controller-gen` annotation of the Prometheus CRD before and
  after, so the deploy log shows the schema advancing. `--force-conflicts`
  because the live CRDs are owned by `helm/Apply`; field manager
  `mt-deploy-crds` makes the ownership visible. Idempotent; harmless on a cold
  cluster. Unit-tested with fake kubectl/helm
  (`scripts/lib/tests/prometheus-crds.test.sh`).

  **Prometheus 3.** Our PromQL was checked against the 3.0 migration list: no
  `holt_winters`, no `le`/`quantile` matchers (only `by (le)` grouping), no
  regex that depends on `.` not matching a newline, no range selector under
  5m. Prometheus 3 validates the scrape `Content-Type` strictly; every
  exporter we scrape sends a valid one, but as belt and braces the Prometheus
  now carries a default scrape class with
  `fallbackScrapeProtocol: PrometheusText0.0.4`, which applies to every scrape
  resource that does not set its own (the operator has no Prometheus-wide
  field for this; the scrape class is how it is expressed).

  **The health gate had to stop shelling into Prometheus.** From chart 85 the
  Prometheus and node-exporter images are distroless, and Grafana 13 and
  kube-state-metrics have no shell either — so `scripts/infra-health-gate`,
  which read the Prometheus API with `kubectl exec … wget`, died on the
  upgraded cluster with `exec: "wget": executable file not found in $PATH` and
  could never have passed again. Both readers now go through the API server's
  service proxy (`mt_prom_http` / `mt_prom_query` in `scripts/lib/common.sh`),
  which assumes nothing inside the container and re-resolves the Service on
  every call, so a Prometheus pod still rolling during the gate's settle window
  no longer strands it on a stale pod name. `scripts/check-health` read the
  alert API the same way and had quietly degraded to "SKIP — Could not query
  Prometheus API" while still reporting "All checks passed"; an unreadable
  alert API is now a counted issue. That check also had to learn the difference
  between the two kinds of firing alert, since making it work again is what
  made them visible: `warning`/`critical` are counted as before, while
  `none`/`info` (the chart's Watchdog and InfoInhibitor, our AlertChannelHeartbeat,
  and upstream's advisory rules) are listed but not counted — counting the
  always-on ones would have made the script report issues on every run forever.
  Their *absence* is now the issue instead: Watchdog and AlertChannelHeartbeat
  fire continuously by design, so a missing one means the alert path is broken.
  `scripts/email-probe-metrics` reads
  through the same helper (an empty result there now means "the probe reports
  nothing", which the old reader could not distinguish from "could not ask").
  `scripts/verify-alerting` is unaffected — Alertmanager 0.34 still ships
  busybox and amtool. The same audit found `apps/deploy-loki.sh`, whose three
  health probes shell into the Loki pod the same way and are equally broken;
  that is **not** fallout from this chart — Loki is deployed from raw manifests
  with its own image pin — and the script is operator-only, run by nothing in
  CI, so it is left as a follow-up with a comment at the call site.

  **One-way door.** A TSDB written by Prometheus 3 is readable only by ≥ 2.55.
  **Rollback recipe**: `helm rollback kube-prometheus-stack -n <monitoring
  namespace>` *plus* `prometheus.prometheusSpec.image.tag: v2.55.1` (the last
  2.x, which reads the v3 TSDB) — revert the chart pin in a PR carrying that
  override so the rollback deploys through CI. Leave the v0.94 CRDs in place:
  they are backward compatible with the old operator, and deleting a CRD
  deletes every object of that kind. Alertmanager route matching still uses
  `match`/`match_re` (deprecated, accepted by 0.34); converting to `matchers`
  is a follow-up, not part of this upgrade.
- The web-search gate is now **fatal on prod and prod-eu, advisory on dev**,
  derived from `MT_ENV` in `deploy-llm-webui.sh`. When the gate was made advisory
  it was made advisory *everywhere*, which was the safe default at the time but
  left production with no protection against exactly the silent wiring regression
  the gate exists to catch. Prod has since passed cleanly twice (canary returning
  29-31 results), confirming its egress IP is not degraded the way rebuilt dev
  clusters are — so the protection can be restored where it matters while dev
  stays advisory. Deriving it in the script rather than in `.woodpecker/` means a
  standalone `./apps/deploy-llm-webui.sh -e prod -t <tenant>` behaves like the
  pipeline; an explicit `WEBSEARCH_GATE_ENFORCE` still overrides either way.

  **The enforcement had to be plumbed through `create_env` to mean anything.**
  `create_env` deliberately treats a non-zero exit from `deploy-llm-webui.sh` as
  non-fatal ("had issues, continuing") because of #446, where a stuck Ollama init
  made deploys flaky — so a bare `exit 1` would have been swallowed and
  `deploy-prod` would have gone green with web search broken, leaving the
  enforcement real only for standalone runs. The script now exits **20** for "an
  enforced gate failed", which `create_env` propagates while every other non-zero
  stays non-fatal. The other caller, `ci/scripts/ci-deploy-app.sh`, invokes the
  script bare under `set -e` and so propagates it too — the two callers had
  different policies, which is why a bare `exit 1` would have been honoured on
  one path and swallowed on the other.
- Renovate tier-2 bumps: `prometheus-blackbox-exporter` 9.8.0 → 11.18.0, and
  `node` 20 → 24 in `dev-env/Dockerfile` (local tooling; node 20 is EOL).
  blackbox is the only one where we override chart values. Diffing the chart's own
  value keys across versions, the single removal is `extraEnvFromSecret` (now
  `extraEnvFrom`), which we do not set — we set only `config`, `resources` and
  `serviceMonitor`, all still present. Rendering both versions against our
  committed values files, the entire diff is chart/version labels, the exporter
  image `v0.26.0` → `v0.28.0`, and three added pod-template labels: the same four objects,
  still `ClusterIP` on 9115, no new RBAC or Ingress, and an identical
  already-hardened `securityContext`. All three probe modules survive, and
  `http_2xx`'s `insecure_skip_verify: false` is confirmed in the rendered output
  (the other two set no `tls_config` and inherit the same default). The chart
  version was confirmed present in its repository index, and the `node:24-bookworm`
  tag against Docker Hub, before writing.

  **Two bumps Renovate offered were deliberately left out of this batch:**
  `reflector` 7.1.288 → 10.0.65, because it holds cluster-wide `secrets: ["*"]`
  and propagates the wildcard TLS cert into tenant namespaces — its mirrors are
  real Secrets that persist independently, so a v10 that started but silently
  stopped reconciling would leave TLS working today and fail at the next cert
  renewal, weeks later, and `wait: true` proves only that the pod started. And
  `node` → 24 for **calendar-automation**, because `.github/dependabot.yml` pins
  node to 22 LTS for the sibling node services with the note that "the prior 20→25
  jump broke CJS/ESM interop" and that a tracking issue gates the next major;
  calendar-automation is CommonJS with native dependencies and simply has no
  Dependabot docker entry, which is why Renovate offered it at all.

### Fixed
- Guests could not get past Keycloak's "Update Account Information" page: it had
  no Submit button (#166). `apps/themes/platform/login/resources/css/styles.css`
  is loaded on every login page, and it hid `#kc-form-buttons`,
  `#kc-form-options`, `#kc-form-login` and every `input#username` /
  `input#password` with `display: none !important`, a leftover from an old
  login form. Its "show again" rules keyed on a `body.show-admin-login` class
  that nothing sets. The stock templates this theme does not override keep
  their buttons in exactly those containers: update-profile, verify-email,
  consent, OTP, update-email, IdP profile review and delete-account. Guests are
  created without a first or last name, so every guest landed on the
  update-profile form (`VERIFY_PROFILE`) with no way to continue except
  pressing Enter. The block is removed. `login.ftl` already hides its admin
  form itself, and its rendered page (accessibility tree and screenshot, before
  and after opening the admin form) is byte-identical with and without the
  block. The same rule also hid the email field on the theme's own
  `login-reset-password.ftl`. That page is deliberately left unchanged: its
  field is now hidden by the template itself (account recovery goes through
  the portal).
  New `e2e/keycloak-theme/form-controls-visible.spec.ts` (run by
  `keycloak-theme-test` in `validate`) drives a nameless guest through the
  profile page by clicking Submit, and grants consent by clicking Yes; both
  fail on the old stylesheet. Shared Keycloak admin/login plumbing moved to
  `e2e/keycloak-theme/helpers.ts`. Deploying rolls Keycloak once (theme-hash
  annotation).
- Tracked restarts in the infra tier never fired (#644). 30 call sites in
  `deploy-pgbouncer.sh`, `deploy-postfix.sh`, `deploy-tailscale-router.sh`,
  `deploy-tailscale-key-rotator.sh`, `deploy-metrics-federation.sh`,
  `deploy-pg-metrics-bridge.sh`, `deploy-headscale-cleanup.sh`,
  `deploy-acme-challenge-cleanup.sh` and `deploy_infra` fed `mt_apply` through a
  pipe (`gen | mt_apply kubectl apply -f -`). bash runs every pipeline member in
  a subshell, so the change flag was set in a throwaway shell and the caller's
  `mt_restart_if_changed` never saw it — independent of, and older than, the
  diff-detection fix in `mt_apply`. Concretely: a Keycloak theme change never
  restarted Keycloak (the comment above that call says it should), and a
  pg-metrics-bridge / metrics-federation config change never rolled its
  Deployment. All 30 sites now use `-f <(gen)`, and a new unit test
  (`scripts/lib/tests/mt-apply-callsites.test.sh`) fails the build on any
  pipeline into or out of `mt_apply`, in both directions, so the shape cannot
  come back.

  Two things the conversion itself required:
  - `mt_apply` now rejects an **empty manifest** (rc 2, with a message naming the
    source) instead of handing it to kubectl. With `-f <(gen)` the generator's
    exit status is invisible to the caller, so a failed `envsubst` or
    `kubectl create --dry-run` would otherwise surface only as kubectl's
    "no objects passed to apply" — or, for a partial write, as a partial apply.
  - `mt_restart_if_changed` now **skips the explicit restart when a rollout is
    already in flight** on the target (`kubectl rollout status --watch=false`
    reports `Waiting for …`). pgbouncer, postfix and tailscale-router embed config
    checksums in their pod templates, so a config change already rolls them via
    the Deployment apply; with the flag finally propagating, the tracked restart
    would have fired a second rollout right behind the first — for PgBouncer,
    churning every tenant's DB connections twice. Every pod the in-flight rollout
    creates starts after the config was applied, so it already has the new
    config. An error or an unrecognised status restarts as before (the
    over-restart direction), and a settled target still restarts.
  - Keycloak is now rolled by a **pod-template annotation carrying a hash of the
    theme content**, not by the theme ConfigMap's byte diff. The tarball in that
    ConfigMap is not reproducible (tar and gzip record mtimes, and every CI clone
    has fresh ones), so the server-side diff reported a change on every deploy;
    with the flag finally propagating, the first CI run of this branch restarted
    Keycloak on a no-op deploy — an auth outage on single-replica environments
    (90 s `minReadySeconds`, one pod in dev) on every deploy, prod included.
    `deploy_infra` now exports `KEYCLOAK_THEME_HASH` (sha256 over the
    git-tracked files of `apps/themes/platform`, so local `.DS_Store` junk cannot
    perturb it) and `values/keycloak-theme.yaml.gotmpl` turns it into
    `podAnnotations`, so `helmfile sync` itself rolls the StatefulSet exactly when
    the theme changed — atomically with the deploy, healed by the next sync if a
    deploy dies half-way, and with no separate `mt_restart_if_changed` that could
    fire on a spurious diff. A real theme change therefore restarts Keycloak,
    which the code has claimed since the tracker was introduced and never did.
- Four more db-init-class Jobs raced their own deletion — #667 fixed the
  pattern but I only caught three of the call sites. `docs-migrations`
  (`apps/deploy-docs.sh`), `nextcloud-install`
  (both sites in `apps/deploy-nextcloud.sh`) and `nextcloud-oidc-config` all
  deleted and immediately recreated, so the same `Error from server
  (AlreadyExists)` was reachable. This is not hypothetical: pipeline 2188 failed
  with `jobs.batch "docs-migrations" already exists`, one file over from the Jobs
  that had just been fixed. (The Job name is a fixed literal — the tenant appears
  only in the namespace — so the CI log's masking of it was incidental.) All four now use `mt_delete_job_wait`, and
  `docs/migrations-job.yaml` and `apps/manifests/nextcloud/install-job.yaml.tpl`
  gain the `ttlSecondsAfterFinished: 300` their siblings already had.

  Found by enumerating **every** `kubectl delete job` call site and checking each
  for a following wait, rather than grepping for one spelling — the mistake that
  hid these the first time. Of the other hits: `deploy-nextcloud.sh` is
  already correct by a different route (`--wait=true` with its exit status
  checked), `deploy-llm.sh` deletes without recreating, and the rest are
  cleanup inside the probe helpers, an error-message string, a test stub, or
  `scripts/migrate-to-tenant-namespaces.sh`, which deletes without recreating.
  `deploy-stalwart.sh` and `deploy-matrix.sh` were already correct via
  their own force-delete-plus-wait loops.
- The `nextcloud-install` deletion in Step 4e (ahead of the cold-start guard)
  was converted too, and it was the most consequential
  of them. It used `kubectl delete job --ignore-not-found --wait=true`, which I
  first recorded as "already correct by a different route" — that was wrong.
  `--wait=true` waits for the **Job object**, and `kubectl delete` defaults to
  `--cascade=background`, so the pod is reaped asynchronously with the default 30s
  grace period (`terminationGracePeriodSeconds` is unset on that Job). Its own
  comment says it exists to remove a live `occ maintenance:install` writer *before*
  the cold-start guard decides whether to drop the database that writer is using —
  and that is exactly what it did not guarantee. A surviving pod can recreate the
  schema after `mt_nc_drop_db_verified` has dropped and verified it, producing the
  "The Login is already being used" failure #548 exists to prevent; on prod the
  schema probe can instead read a partial schema and refuse with a misleading
  "dropping the DB would destroy tenant data". No prod data-loss path, because the
  drop is `DROP DATABASE ... WITH (FORCE)` and is verified afterwards — but the
  window was real. `mt_delete_job_wait` force-deletes with `--grace-period=0`,
  sweeps pods by `job-name`, and polls until the API server confirms removal.
- `docs/nextcloud-oidc-config-job.yaml.tpl` also gains the TTL, which it had been
  missing while its four siblings all carried 300.

  One deliberate trade-off: `ttlSecondsAfterFinished` applies to `Failed` as well
  as `Complete`, so a failed Job and its pods now disappear five minutes after
  failing. In-run diagnostics are unaffected — `poll_job_complete` detects the
  `Failed` condition within one 5s interval and dumps logs immediately — but
  post-hoc inspection of an old pipeline loses the Job object, and relies on Loki
  retention for the pod logs.
  `scripts/run_perf:219` has the same race but is deliberately left alone — it
  does not source `scripts/lib/common.sh`, so calling the helper there would be an
  unbound command and would abort the script under `set -euo pipefail`. It needs
  the library wired in first.
- The roundcube db-init Job escapes single quotes in the database password before
  interpolating it into a SQL literal, as its four siblings (stalwart, synapse,
  docs, nextcloud) already did. The password is deliberately not in
  `deploy-roundcube.sh`'s `envsubst` list, so it is expanded inside the container
  straight into `PASSWORD '...'` — a generated password containing `'` produced
  `ERROR: syntax error at or near "with"` and cascaded into four further
  failures. Operator-controlled input, so this was a latent deploy-breaker rather
  than an injection risk. (#664)
- The roundcube db-init Job now runs every `psql` with `-v ON_ERROR_STOP=1`, as
  its four siblings already did and it did **nowhere**. Without it psql exits 0
  on a SQL error, so `set -e` never fired, the container exited 0 and the Job
  reported `Complete` — meaning `REVOKE CONNECT ON DATABASE ... FROM PUBLIC` and
  `REVOKE ALL ON SCHEMA public FROM PUBLIC`, the cross-tenant isolation controls,
  could silently not apply while the deploy reported success. This is also what
  let the #664 quoting bug cascade quietly.
- That Job no longer wraps the password in a `DO $$ ... $$` block — it was the
  only one of the five templates that did. Dollar-quoting consumes raw characters
  until its matching tag and ignores single quotes inside the body, so a password
  containing `$$` terminates the block early and the rest parses as top-level SQL;
  doubling `'` cannot prevent that. Replaced with the siblings' flat
  role-exists-then-CREATE/ALTER form, keeping the password on stdin rather than in
  `psql -c` argv (where the siblings leave it visible in `/proc/<pid>/cmdline`).
  Verified end to end against a throwaway PostgreSQL 17 container with the password
  `a'b$$c;DROP--d`: the role is created, authenticates, the run is idempotent,
  `PUBLIC` ends up unable to CONNECT, and an erroring statement now exits 3
  instead of 0.
- The perf k6 Jobs could never pull their image, and fixing that exposed a
  second, quieter problem. All six manifests hardcoded the literal
  `ghcr.io/YOUR_ORG/mothertree-perf:latest` and **nothing substituted it** —
  `scripts/run_perf` injects env vars with `yq` and never runs `envsubst`, while
  `apps/scripts/perf/run-k8s.sh` does run `envsubst` but `YOUR_ORG` is a bare
  literal, not a variable. `scripts/lib/image-tags.sh` has exported a correct
  `PERF_IMAGE` all along; no manifest referenced it and neither runner sourced it.
  It failed closed (`docker pull` rejects the reference — `repository name must
  be lowercase` — so kubelet reported `InvalidImageName`), but the Jobs were
  unrunnable, which is likely why the k6 version drift behind them went unnoticed.
  The manifests now use `${PERF_IMAGE}` like every other first-party image, and
  both runners resolve it: `run-k8s.sh` through its existing `envsubst`,
  `run_perf` by setting the field with `yq`.
  (partial #665 — the securityContext/limits half of that issue is untouched)
- `PERF_IMAGE_TAG` was `0.1.0` while `perf/VERSION` is `0.2.2` — perf was the only
  component whose pin disagreed with its VERSION file (admin-portal, account-portal
  and roundcube all match). Because nothing ever consumed `PERF_IMAGE`, the
  version-bump discipline had never reached it. Left alone, the fix above would
  have turned a loud `InvalidImageName` into a **silently stale image**: an
  operator runs a load test — possibly against prod — believing they are running
  what they just built. Pin corrected to `0.2.2`.
- `run_perf` now builds the tag it pins. It called `build-k6-image.sh` with no
  `IMAGE_TAG`, so the build pushed `:latest` while the manifest pinned
  `$PERF_IMAGE` — "Image built and pushed successfully" followed by a run against
  a different image. It now passes `IMAGE_TAG="$PERF_IMAGE"` and resolves the ref
  before building rather than after.
- `run_perf` refuses to run against prod without `--yes`, matching
  `apps/scripts/perf/run-k8s.sh`, which already did. It sources prod secrets,
  targets the prod cluster and starts a real load test with no prompt; the missing
  gate was inert only while the Jobs could not start at all.
- `ci/scripts/version-check.sh` now asserts every component's image pin in
  `apps/image-versions.env` matches its VERSION file, so the drift above cannot
  recur. It runs **unconditionally**, not only when a component's sources changed,
  because that is exactly the shape of the bug: `perf/VERSION` moved
  0.1.0 → 0.2.1 → 0.2.2 across two Renovate batches while `PERF_IMAGE_TAG` stayed
  at 0.1.0, and `version-check.sh` explicitly excludes `image-versions.env` from
  source detection, so nothing ever compared the two. Verified by mutation:
  restoring `PERF_IMAGE_TAG=0.1.0` makes the check fail with the fix to apply, and
  removing the key entirely fails too. All four components match today, so this
  adds a guard without red-lining CI.

  Three things about the gate that took review to get right. It runs **above** the
  script's early `exit 0`, because that exit is reached not only when a branch
  matches its base but whenever `git fetch` fails — the fetch is `|| true` and the
  diff is `2>/dev/null || echo ""` — so an unreachable forge would have made the
  new invariant pass vacuously, which is the failure mode it exists to prevent.
  Verified: with the base ref unavailable and a mismatched pin, it still exits 1.
  It also asserts that **every** `*_IMAGE_TAG` key present in the file has a
  corresponding check, so a fifth component cannot be silently unguarded — the
  same "nothing ever compared them" bug one level up. And because the pin is
  documented as an independent rollout lever, a deliberate mismatch (a rollback,
  or build-now-deploy-later) is still possible via `MT_ALLOW_PIN_DRIFT=1`, named
  in the failure message itself since that is where an operator will be looking
  mid-incident. `apps/image-versions.env` now states the invariant and that
  escape, because the gate feeds validate → mothertree-build → deploy-prod: a
  blocked rollback would not deploy even if the red check were force-merged past.
- A local `run_perf` build no longer overwrites the CI-owned semver tag. Pinning
  the built ref was necessary, but `IMAGE_TAG="$PERF_IMAGE"` meant a local run
  pushed over `:0.2.2` — and since `ci/scripts/build-image.sh` treats an existing
  tag as done (it *pulls* that image and retags `:latest` from it), a locally
  built image would have become canonical for **both** tags with no pipeline
  rebuilding it short of a VERSION bump. Local builds now push and pin
  `<version>-dev-<sha>` (`-dirty` when the tree is — detected with
  `git status --porcelain`, since `git diff --quiet` compares against the *index*
  and so reports a staged-but-uncommitted tree as clean while the Docker build
  context does include those changes), while `--skip-build` still uses the clean
  CI tag. `PLATFORMS="linux/amd64"` is now passed as CI does, and
  `build-k6-image.sh` now actually forwards it as `--platform`: it computed the
  list (defaulting to multi-arch under `PUSH=true`) but called plain
  `docker build` without it, so the pushed architecture followed the host — an
  Apple Silicon build would have pushed an arm64 image the amd64 nodes cannot
  run.
- Both runners now reject an unresolved placeholder registry instead of asserting
  a value that cannot be empty: `image-tags.sh` uses `${PERF_IMAGE:-...}`, so a
  non-empty check is dead code, while a `YOUR_ORG` placeholder reaching `kubectl`
  is the failure that actually happens. `run-k8s.sh` also exits rather than
  applying the template literally when `envsubst` is missing, and cleans up its
  rendered manifest on every exit path.
- A lost `kubectl` attach no longer fails a deploy over a check it could not run.
  `mt_coredns_rewrite_verify` already distinguished "definitely not converged"
  (rc 1) from "could not determine" (rc 2), but both call sites collapsed them
  and aborted on either. On 2026-09-11 a transport flake on a freshly rebuilt dev
  cluster produced rc 2, which failed `deploy-dev-llm`, which skipped
  `mothertree-build`, which skipped `deploy-prod` — so two already-merged PRs
  never reached production. The rewrite had in fact propagated correctly (both
  CoreDNS replicas answered with the right address when checked by hand). New
  `mt_coredns_rewrite_require` applies the policy in one place: rc 1 aborts, rc 2
  warns loudly and proceeds. Probes gating a *destructive* action must keep
  failing closed — that is what stops a lost attach being read as "schema
  missing" and triggering a `DROP SCHEMA` (#623) — so this helper is documented
  as read-only-verification only. (#662)
- db-init Jobs no longer race their own deletion. `kubectl delete job` can return
  before the API server drops the object, so delete-then-recreate could fail with
  `Error from server (AlreadyExists)` — and Jobs are largely immutable, so
  `apply` cannot absorb it. That broke pipeline 2173. stalwart and synapse
  open-coded a wait; docs, nextcloud and roundcube did not. New
  `mt_delete_job_wait` is that logic once: force-delete, drop orphaned pods
  carrying the `job-name` label, then poll until the object is gone, failing with
  the manual-recovery command rather than recreating into the window. Also adds
  the `ttlSecondsAfterFinished: 300` that the three working siblings already set
  to `docs/db-init-job.yaml.tpl` and `docs/nextcloud-db-init-job.yaml.tpl`, so
  completed Jobs stop accumulating. (#667)
- `mt_delete_job_wait` distinguishes "the server said NotFound" from "we could
  not reach the server": a bare non-zero `kubectl get` was previously read as
  "job absent", so an unreachable API or expired kubeconfig would have returned
  success and let the caller recreate into an existing Job — the same
  transport-vs-answer conflation #623 exists to prevent, in a helper sitting
  beside the #623 probes. Also guards a 0/non-numeric timeout, which made `seq`
  empty so the poll loop never ran and the function fell through reporting
  "gone" without having looked. (That one fails open only on GNU coreutils —
  BSD `seq 1 0` counts *down* — so it reproduces on CI but not on a Mac.)
- The no-verdict path of the CoreDNS check now emits a fixed, greppable
  `MT_COREDNS_VERIFY_INDETERMINATE` token. rc 2 is meant to be a transient
  flake, but nothing can distinguish transient from structural (probe pod
  unschedulable, image pull blocked, NetworkPolicy) — so if it ever became
  permanent the gate would be vacuous while still appearing present in the log.
  A run of these is now findable.
- Renovate tier-1 major bumps, batched: GitHub Actions (`actions/checkout` v4→v7,
  `actions/setup-python` v5→v7, `github/codeql-action` v3→v4), `grafana/k6`→2.2.0,
  `redis`→8 and `postgres`→18 in the perf and db-init Jobs. No deployed runtime
  moves: the Postgres server stays PG 17 (`pg_version` in `ansible/playbook.yml`,
  which Renovate does not manage), and the real Redis was already on
  `redis:8-alpine`. The db-init Jobs are `psql` only — no `pg_dump`/`pg_restore`,
  so the one direction that genuinely breaks across versions is not in play. (The
  two `pgbench.yaml` Jobs are *not* read-only — `pgbench -i` recreates the
  `pgbench_*` tables and loads ~100k rows — but nothing in CI or `scripts/run_perf`
  applies them; they are manual-only.) Every tag was confirmed against the registry
  before writing. Two of these have a clock on them — CodeQL Action v3 is deprecated in
  December 2026, and `actions/checkout@v4` already emits Node 20 deprecation
  warnings on GitHub's runners.

### Fixed
- `perf/VERSION` bumped 0.2.1 → 0.2.2 so the k6 change actually ships.
  `ci/scripts/build-image.sh` skips the build when `mothertree-perf:$TAG` already
  exists and merely re-points `:latest` at the existing tag — and the six k6 Jobs
  consume `:latest`. Since #600 already published `0.2.1` (from a k6 0.49.0 base),
  leaving `perf/VERSION` alone would have logged "already exists, skipping build"
  and shipped the old image while the diff claimed otherwise. Same tag-collision
  trap as #650/#360.
- The k6 perf image was built from `grafana/k6:0.49.0`, not the `0.59.0` in
  `perf/docker/k6-runner.Dockerfile`: `apps/scripts/perf/build-k6-image.sh` passes
  its own default through `--build-arg K6_IMAGE=`, which overrides the Dockerfile
  `ARG`. Only the Dockerfile was under Renovate, so the pin that actually wins was
  unmanaged and ten minor versions behind — and a Renovate bump of the Dockerfile
  alone would have been a no-op. Both pins now say `2.2.0`, and
  `renovate.json5` covers the script so they cannot drift apart again.
- **Two of the six k6 entrypoints could not compile at all** under the version the
  image was actually built from. `perf/k6/docs/load.js` fails on the object spread
  (`...docData` in `perf/k6/docs/documents.js`) and `perf/k6/docs/discover.js`
  fails at 119:39 — both `SyntaxError` under 0.49.0's Babel-based compiler, both
  clean on 2.2.0. Verified by running `k6 archive` over every script in `perf/k6/`
  against both versions.
- The web-search deploy gate no longer fails a deploy when it simply **could not
  run**. `apps/websearch-gate/websearch-gate.py` now separates two outcomes that
  it previously collapsed into one exit code: **3 = regression** (the SearXNG
  canary proved upstream search works and our chat path still cited no sources —
  the silent 0.9.6→0.11 breakage the gate exists to catch) and **2 = cannot run**
  (upstream engines refused the cluster's egress IP, Ollama down, model or key
  missing). `deploy-llm-webui.sh` classifies the result; exit 2 warns and
  continues, because "cannot run the test" is not "the test failed". The
  regression verdict is 3 rather than 1 because the gate is delivered over
  `kubectl exec`, which reports its own transport failures as 1 — sharing the
  code would let an unreachable API be announced as broken web search.
  On 2026-09-10 the old behavior took the whole PR queue down — #658, #657, #625
  and #639 all failed `deploy-dev-llm` for a reason none of them caused, after
  the on-demand dev cluster was rebuilt onto a fresh Linode egress IP that
  duckduckgo and startpage CAPTCHA from the first query. Exit 3 is also
  non-fatal by default for now; set `WEBSEARCH_GATE_ENFORCE=1` to re-arm the
  gate as a deploy blocker. See `docs/plans/llm/web-search.md`.
- The web-search gate's pass is now corroborated, not assumed: `kubectl exec -i`
  delivering empty or truncated stdin leaves `python3 -` reading EOF and exiting
  0, which the deploy would have reported as a pass having tested nothing (the
  same class as the Roundcube schema-verify false negative). A pass now requires
  the gate's own `GATE PASS:` line in the captured output. A missing or
  unreadable gate script is also checked before delivery and stays fatal, so a
  moved file cannot turn the gate into a silent permanent no-op.
- The gate's canary failure message now names the engines that refused, from the
  `unresponsive_engines` array SearXNG already returns in the body the canary
  parses and discarded. It previously reported a bare `HTTP 200, 0 results`,
  which reads as "search backend down" and sent an investigation to the wrong
  place — the backend was healthy and the engines were CAPTCHA'd.
- `mt_apply` (the conditional-restart change tracker in `scripts/lib/common.sh`)
  now decides "changed" with a server-side `kubectl diff` of the manifest
  instead of grepping "configured" out of the `kubectl apply` output.
  Client-side apply prints "configured" whenever it *sends* a patch, even one
  the API server turns into a no-op — every Secret generated by
  `kubectl create --dry-run=client -o yaml`, every `stringData` Secret, and
  any manifest with a quantity the server normalises (`cpu: 2000m` → `2`).
  That made `mt_restart_if_changed` restart Ollama (with a 1.3 GB model
  re-download from the S3 model cache, a 38 Mbit/s inbound burst on the node
  and 5–12 min of deploy time), Jitsi Prosody, Roundcube, both portals and
  Open WebUI on **every** deploy of every environment — exactly the
  disruption the tracker exists to prevent. Diff output is discarded so
  Secret data never reaches deploy logs; when diff cannot run (rc > 1) the
  old output grep is used with a warning. Covered by
  `scripts/lib/tests/mt-apply.test.sh`.

### Security
- The Tailscale sidecars of the metrics federation pair and of the subnet
  router can no longer read every Secret in their namespace: `get/update/patch`
  on Secrets is now restricted to their own fixed-name state Secret
  (`create` stays namespace-wide — RBAC cannot restrict it by name and the
  sidecar needs it on first start). Until now the federation ServiceAccount
  could read the Grafana and Alertmanager Secrets in `infra-monitoring`.
- The `headscale-cleanup` CronJob hands its Headscale API key to curl through
  a config file on stdin instead of `-H` on argv (argv is readable by every
  process in the pod).
- Keycloak `26.5.1` → `26.7.2` (`apps/values/keycloak-codecentric.yaml`).
  Fixes CVE-2026-18963 (keycloak/keycloak#51833, severity critical): an
  unauthenticated attacker who knows a username could complete the built-in
  `reset credentials` flow without the emailed action token and set a new
  password — full account takeover, bypassing OTP. Every 26.0–26.7.1 community
  release is affected and `26.7.2` is the only patched public image (26.4.15 /
  26.6.6 are Red Hat-only tags). All tenant realms have "Forgot password"
  enabled, so this platform was exploitable. Crosses the 26.6 and 26.7 minor
  lines; see the upgrade notes in the PR for what was checked.
- phasetwo `keycloak-magic-link` provider `0.57` → `0.75`, now pinned by
  SHA-256 in the init container. Required by the Keycloak bump: KC ≥ 26.6.3
  renamed `Cors.allowedOrigins(AccessToken)` → `checkAllowedOrigins()`, and
  0.57 threw `NoSuchMethodError` on every magic-link REST call (seen on the
  dev deploy). 0.72 is the first compatible release.
### Added
- Post-deploy alerting self-test (`scripts/verify-alerting`, run by
  `ci/scripts/ci-deploy.sh` right after `deploy_infra` in every environment):
  fires a synthetic `AlertingSelfTest` into Alertmanager with `amtool` and
  requires, within two minutes, that Alertmanager's webhook notification
  counter rose, its failure counter did not, and the matrix-alertmanager
  bridge's Matrix send counter rose — i.e. a message really reached Matrix.
  Anything else fails the deploy; an unreadable verdict is a failure, not a
  pass. The alert is routed to the deploy room (`selftest` receiver) so the
  alerts room stays alert-only. prod-eu ran eleven weeks with every alert
  undeliverable and nothing was red; this makes that a red pipeline.
- Out-of-band notification-outage signal on prod and prod-eu:
  `AlertmanagerFailedToSendAlerts` / `AlertmanagerClusterFailedToSendAlerts`
  are additionally routed to a `deadman-fail` receiver that hits the
  healthchecks deadman URL's `/fail` endpoint, so a Matrix delivery outage
  flips the healthchecks check to failed immediately instead of waiting for
  the deadman to expire.
- Keycloak user + admin event logging is now enabled on every tenant realm
  (`docs/keycloak-realm-config.json.tpl`: `eventsEnabled`, `adminEventsEnabled`,
  90-day `eventsExpiration`, 90-day `adminEventsExpiration` realm attribute,
  `jboss-logging` listener), with a read-back drift
  gate in `docs/import-keycloak-realm.sh` that fails the deploy if the setting
  did not apply. Until now only one realm had events on, so an incident such as
  CVE-2026-18963 could not be hunted after the fact (no SEND_RESET_PASSWORD /
  UPDATE_PASSWORD trail). Applies to existing realms on the next `create_env`.

- Every Tailscale-sidecar deploy script (`deploy-pgbouncer.sh`,
  `deploy-pg-metrics-bridge.sh`, `deploy-tailscale-router.sh`,
  `deploy-metrics-federation.sh`) now proves the mesh before reporting success:
  `mt_wait_for_tailscale_sidecar` (new in `scripts/lib/common.sh`) requires
  every pod's sidecar to report `BackendState=Running`, online, and carrying the
  component's ACL tag — failing fast on `authkey expired` / an untagged node
  with the repair command in the message — and a positive control hits the real
  target through the tunnel (`mt_tailscale_sidecar_fetch`: postgres_exporter on
  the PG VM for the bridge, the exposer's `/-/ready` for the federation consumer;
  `mt_tailscale_sidecar_tcp_check`: PostgreSQL :5432 for PgBouncer). A Ready pod
  used to say nothing about the tunnel — socat's readiness probe is a TCP check
  on its own listener — so the bridge sat "Ready" with a dead tunnel on prod for
  four days and on dev after every cold start since March (#613).
- `tailscale.rules` alert group (`TailscaleSidecarAuthFailing`,
  `TailscaleSidecarNotReady`) on `kube_pod_init_container_status_*{container="tailscale"}`:
  the sidecars are native (restartable init) containers, which the stock
  `KubePodCrashLooping` / `KubeContainerHighRestartRate` rules never see because
  those read `kube_pod_container_*`. Both expressions fire on the live prod
  outage and nowhere else (#613).
### Changed
- Retired the `woodpecker-queue-unjam` cron on the CI server (script + `*/5`
  cron removed by `ci/ansible/playbook.yml`). It restarted `woodpecker-server`
  and `woodpecker-agent` whenever it saw a "resubmitting expired task" loop
  together with zombie `tasks` rows — but both of those signals are produced by
  *cancelled* pipelines, and `cancel_previous_pipeline_events: [pull_request]`
  cancels a pipeline every time a bot opens PRs in a burst. A Renovate batch
  therefore manufactures the exact fingerprint of the bug the script hunted.
  On 2026-09-09 it fired at 11:40:01Z ("JAM DETECTED (loop=23, zombies=27)")
  and stopped both services while four pipelines were legitimately running,
  killing #2126/#2127/#2131/#2132 mid-flight (PRs #640-#643). The queue was
  never starved. The defect is structural rather than a mistuned threshold:
  neither signal reports whether other work is in flight, so a blind
  `systemctl stop` can never be safe. This is not "upstream fixed it" — the
  fingerprint was still present on the day it was retired, on the Woodpecker
  the CI host was actually running at the time (the playbook pin was ahead of
  the host, which had not been reprovisioned since that bump). A genuine jam
  is now an operator action.
- `woodpecker-server` now gets a systemd `Restart=on-failure` drop-in. The
  packaged unit shipped no `Restart=` at all, while the agent unit declares
  `Requires=woodpecker-server.service` — so a server crash took the agent down
  with it and nothing brought either back. The retired unjam cron's `is-failed`
  branch was the only automatic recovery; systemd is a strictly better owner,
  since it restarts a *crashed* unit with no notion of a "jam" and will never
  stop a healthy one. The drop-in notifies `daemon-reload` only, never a
  restart, so applying it cannot disturb in-flight pipelines.
- Retiring the unjam cron also removes its leftovers: its log, lock file, and
  the orphaned `woodpecker.sqlite.bak-autounjam-*` snapshots it used to prune
  itself (several GB of full DB copies holding the CI secret store, which
  would otherwise outlive any credential rotation). Deliberate operator
  `bak-pre-*` rollback snapshots are left untouched.
- `deploy_infra` now waits for every DaemonSet in the infra namespaces it
  owns to converge after the tier=system helmfile sync, and aborts the deploy
  on crash-looping / unpullable pods or a stalled rollout (new
  `mt_wait_for_daemonset` in `scripts/lib/common.sh`). `helmfile sync`
  returns as soon as the API objects are updated, so a broken pod template
  used to leave a half-rolled DaemonSet behind while the deploy reported
  success (#612). A broken system DaemonSet now stops the deploy before
  tenant apps, on dev and on prod.
- New post-deploy `infra-health-gate` step in the dev pipeline
  (`scripts/infra-health-gate`, via `ci-deploy-app.sh dev infra-gate`): asks
  Prometheus the raw questions the alert rules would answer 5–15 minutes
  later — crash-looping containers (regular and init/sidecar), DaemonSets
  with ready < desired or updated < desired, Deployments short of replicas —
  scoped to the shared infra namespaces `deploy_infra` owns (`infra-llm`
  excluded), re-sampled for up to 3 minutes while rollouts settle, and fails
  the PR. Known tracked breakage is declared with `INFRA_GATE_IGNORE` next to
  its issue number and printed as IGNORED rather than dropped (#612). The
  DaemonSet gate excludes pods on NotReady nodes, caps its total wait at 10
  minutes, and has an operator override (`MT_SKIP_DAEMONSET_GATE=1`).
- On-demand dev cluster grows to 4 nodes (`phase1-dev` pool count 3 → 4):
  at 3 nodes the pool ran 85-99% memory-requested with no autoscaler, and
  the kubelet evicted LLM pods whenever inference ran (memory-pressure
  taints, CoreDNS rollout timeouts, e2e flakes). To offset the cost, the
  idle reaper's threshold drops from 2h to 1.5h (`reaper_idle_hours` in the
  platform config, plus matching defaults in `scripts/dev-reaper.sh` and
  `ci/ansible/templates/reaper.env.j2`). Takes effect on the next dev
  bring-up (node count) and the next CI provisioning run
  (`provision-ci.sh --ansible-only`, reaper threshold).

- Tailscale sidecar pre-auth keys are now **verified against Headscale on
  every deploy and daily**, and minted through the Headscale API instead of
  being copied out of the vaults (`scripts/lib/tailscale-keys.sh`, shared by
  the four sidecar deploy scripts, the `tailscale-key-rotator` CronJob and the
  new `scripts/check-tailscale-keys` operator CLI). The rotator used to pick
  the longest-lived Headscale key *for the tag* and never looked at the key the
  Kubernetes Secret actually held; it now reads that key, matches it by its
  redacted prefix and rotates when it is missing, single-use, untagged, expired
  or within 30 days of expiry — then restarts the Deployment and requires the
  sidecar to log a successful `tailscale up`. The two metrics-federation
  sidecars are covered too. CronJob runs daily (was weekly), keeps one failed
  Job, no in-Job retry, 48h TTL. `scripts/rotate-tailscale-keys.sh` (SSH to the
  Headscale VM, wrote keys into the secrets YAML) is removed; the per-component
  `tailscale.*_authkey` vault entries are no longer read (#613).
### Added
- `vector-config-validate` CI step (`ci/scripts/vector-validate.sh`): renders
  the Vector ConfigMap from the helmfile for every environment and runs
  `vector validate` inside the exact image the DaemonSet will run, so a
  config key the new Vector version no longer accepts fails the PR before any
  cluster is touched. `helmfile lint` only checks chart templating and could
  not see this class of breakage (#612). The dummy `requiredEnv` values the
  lint steps need now live in `ci/scripts/lib/helmfile-lint-env.sh`.
- Open WebUI upgraded to 0.11.0 and the web-search wiring adjusted for it:
  the 0.11 forced-RAG handler only runs under legacy function calling, so
  `DEFAULT_MODEL_PARAMS={"function_calling":"legacy"}` is set in the tenant
  template (fresh DBs) and `deploy-llm-webui.sh` upserts
  `models.default_params` into webui.db for existing installs. The
  feature permission (`features.web_search`)
  defaults to enabled on 0.11.0, so no per-user grants are needed. Verified
  live on dev as a role=user JWT: search triggers, sources + citations
  returned, answer cites the fetched 2026 population figure.
- Web-search functional gate in `deploy-llm-webui.sh` (step 11,
  `apps/websearch-gate/websearch-gate.py`): after every Open WebUI deploy,
  the gate runs inside the pod as a provisioned role=`user` account and
  verifies the feature end to end — SearXNG JSON canary, then a chat
  completion with `features.web_search=true` asserting the response cites a
  non-empty `sources` array (structural assertion, so LLM nondeterminism
  cannot flake it). Catches upgrades that break search without breaking the
  deployment (pod healthy, OIDC fine, model list renders, but search
  silently never runs — the 0.9.6→0.11 native-function-calling regression).
  Verified to pass on 0.9.6 with current wiring, pass on 0.11.0 with
  `function_calling=legacy`, and fail (no sources) on a naive 0.11.0 bump.
  Originally failed the deploy on any non-zero exit; now advisory, and
  reports whether it reached a verdict at all — see the `### Fixed` entry
  above.
- LLM web search for Open WebUI, self-hosted via SearXNG (the alternative
  provider route from `docs/plans/llm/web-search.md`; no external API key).
  A shared `searxng` deployment now lives in `infra-llm`
  (`apps/manifests/llm/searxng.yaml`, deployed by `apps/deploy-llm.sh`) and
  serves an Open WebUI-compatible JSON search API. All Open WebUI tenant
  deployments (`apps/manifests/llm/open-webui-tenant.yaml.tpl`) enable web
  search against it with `ENABLE_WEB_SEARCH=true`, `WEB_SEARCH_ENGINE=searxng`,
  `SEARXNG_QUERY_URL`, and `BYPASS_WEB_SEARCH_EMBEDDING_AND_RETRIEVAL=true`.
  The bypass flag is a narrow workaround for the 0.9.6 RAG gap where
  `type: web_search` collections are dropped by the retrieval access-control
  path: page texts go straight into the chat context, and file/knowledge-base
  RAG access control is unaffected. Also sets
  `BYPASS_MODEL_ACCESS_CONTROL=true`: 0.9.6 filters `/api/models` for
  non-admin users through per-model access control and drops non-registered
  (Ollama) models, so regular users saw an empty model selector; the flag is
  the documented escape hatch and per-model grants are not used on the shared
  single-model setup. Verified end-to-end on dev (SearXNG JSON API → Open
  WebUI retrieval → sources + cited answer; user-role JWT sees both models).

### Fixed
- Dev CSI block volumes no longer leak on every cluster recycle. Dev now
  provisions Loki's volume from a dev-only StorageClass
  (`apps/manifests/loki/dev-storageclass.yaml`, applied by `deploy_infra`)
  that stamps the Linode tag `dev` on each volume and reclaims on delete, so
  `scripts/destroy-dev-cluster.sh`'s existing pass-1 sweep positively
  identifies and removes any leftover — the untagged pass 2 stays opt-in
  because prod shares the region. 29 orphaned volumes (~$29/month, and the
  account's active-services cap in June) had accumulated since the sweep was
  made opt-in in May. A warm dev cluster is migrated once: the Loki
  StatefulSet and its PVC are recreated on the new class (dev logs discarded).
- Nextcloud cold-start DB poison (#548): a tenant deploy that finds NO
  `nextcloud-identity` Secret (fresh cluster) but a fully installed
  `nextcloud_<tenant>` database (left on the always-up PostgreSQL VM by a
  previous cluster lifetime) no longer runs `occ maintenance:install` into
  "The Login is already being used". `apps/deploy-nextcloud.sh` now probes the
  leased tenant's DB for a Nextcloud schema before the install Job with an
  explicit verdict (a lost `kubectl` answer is UNKNOWN and aborts without
  touching anything); on dev a verified orphan is dropped and reinstalled
  fresh, on every other environment the deploy refuses and explains. The
  guard is scoped to the tenant being deployed. The cluster-wide sweep in
  `scripts/dev-bringup.sh` — which read a lost catalog listing as "no
  databases" (pipelines 1906, 2108) and could drop a tenant another pipeline
  was installing — is removed; the teardown listing in
  `scripts/destroy-dev-cluster.sh` now reports a failed listing instead of
  silently skipping the drop. Library: `scripts/lib/nextcloud-db.sh`, unit
  tests in `scripts/lib/tests/nextcloud-db.test.sh`.
- Cross-cluster metrics federation no longer breaks when the prod-eu exposer
  pod is recreated. Both federation pods now keep a fixed-name Tailscale state
  Secret (`<name>-tailscale-state`, like the subnet router) so a recreation
  re-registers the same Headscale node and keeps its mesh IP; the consumer
  discovers the exposer's current IP from the Headscale node list at deploy
  time — **`metrics_federation.source_env` is now required for
  `role: consumer`** (the exposer's environment) and
  `metrics_federation.source_mesh_ip` is only a fallback for when no exposer
  is online. The consumer's mesh positive control is fatal when Headscale
  listed the exposer online and it still does not answer (our defect), and a
  loud non-fatal warning when the fallback address was used (the other
  cluster is down; `MetricsFederationDown` covers it). The first deploy adopts
  the running pod's per-pod state under the fixed name, so the live node
  identity is preserved; a lost API/exec answer during that adoption fails
  the deploy instead of silently registering a fresh node. Prometheus on the
  consumer scrapes the bridge (one series through the tunnel) and a
  `MetricsFederationDown` alert covers the path.
- Per-pod Tailscale state Secrets left behind by pod churn (pgbouncer,
  pg-metrics-bridge, the federation pair) are pruned by their deploy scripts
  once the pod is gone (listing Secret names only), and the `headscale-cleanup`
  CronJob now also removes federation nodes that have been offline for 7 days
  or more (never online ones).
- External-DNS tenants (`dns_external: true`): the HTTP-01 multi-SAN
  certificate is now issued over the enabled service hosts that currently
  resolve to our ingress LB, instead of over all of them. HTTP-01 is
  all-or-nothing, so one host whose CNAME the tenant had not created yet kept
  the whole order pending and left the live hosts serving an expired,
  mismatched cert (ingress-nginx's fake cert) for months. `create_env` now
  resolves each candidate (`mt_partition_hosts_by_target` in
  `scripts/lib/common.sh`), lists the excluded ones with the reason, fails
  fast if none point at us, and cert-manager re-issues automatically on the
  first deploy after a missing CNAME lands. The lookup is fail-closed and
  tri-state (resolved / definite negative / resolver error): only an
  NXDOMAIN or NODATA answer from `dig` may exclude a host; a timeout or
  SERVFAIL is retried with backoff, then against public resolvers, and if
  it persists the deploy aborts rather than dropping a live host from the
  certificate (which would re-issue a smaller cert and break that host until
  the next deploy). The answer section is integrity-checked against the
  header's record count, so output dig could not fully parse (a `.digrc`
  that reshapes columns, a truncated response, an unrecognised record) is an
  error, never a negative; the admin-portal cold-start gate for external-DNS
  tenants uses the same verdict; the check is IPv4-only. Unit-tested in
  `scripts/tests/test-dns-helpers.sh` (new `shell-unit-tests` validate step).
- Tenant public-endpoint probes on every environment except prod referenced
  the blackbox modules `http_2xx_ext` / `http_synapse_ext`, which do not exist
  in `apps/values/blackbox-exporter.yaml` (they belonged to the SOCKS egress
  proxy removed with the VPN server in #281): blackbox answered HTTP 400 and
  `TargetDown` fired permanently for `<tenant>-endpoints` and
  `<tenant>-synapse-api` on prod-eu. `create_env` now uses the direct modules
  everywhere, refuses a module missing from the values file, and decides from
  the live ingress-nginx `use-proxy-protocol` setting plus the tenant's
  Cloudflare-proxy state (`mt_public_hosts_probeable_from_cluster`, not
  `MT_ENV`) whether a pod can reach the public hosts at all. Where it cannot
  (dev: PROXY protocol on, DNS-only records, and no egress proxy left) the
  public Probes are skipped with a warning and stale ones deleted; the
  internal probe is always deployed
  (`apps/manifests/monitoring/internal-probes.yaml.tpl`). For external-DNS
  tenants the public probe targets are also limited to the hosts that
  currently resolve to our ingress (same rule as the certificate), so a
  CNAME the tenant has not published yet does not raise `EndpointDown`.
- `mt_wait_for_daemonset` no longer fails fast on Terminating pods. When a
  rollout replaces a crash-looping DaemonSet pod, the old pod keeps reporting
  `CrashLoopBackOff` for a few seconds until it is gone; the gate could abort
  `deploy_infra` on exactly the deploy that fixes the DaemonSet (#612).
- Vector log collection crash-looped on every node that received a new pod
  after the `vector/vector` chart bump 0.46.0 → 0.58.0 (#600):
  `apps/values/vector.yaml` still set `api.playground`, which Vector 0.55
  removed, so the 0.58 binary exited with a configuration error before
  starting. The DaemonSet rollout stalled at the first node and nodes that
  did get a new pod shipped no logs. Dropped the key (#612).
- LLM stack memory-pressure eviction storms on the fixed-size dev pool
  (autoscaling is disabled there): the web-search gate's inference left the
  model resident in Ollama for `OLLAMA_KEEP_ALIVE` (30m) — ~1.7Gi squatting
  after every deploy — which pushed nodes into memory-pressure eviction
  (webui/ollama pods killed, `NoSchedule` taints, CoreDNS rollout timeouts
  failing unrelated deploy steps). The gate now unloads the model
  (`keep_alive: 0`) after its check, pass or fail. Ollama's Deployment also
  switches to kill-before-create rollouts (`maxUnavailable: 1, maxSurge: 0`):
  with surge, old + new pods need both memory requests simultaneously, which
  cannot schedule on the packed fixed-size pool and wedged the rollout
  Pending forever.
- Recurring `deploy-dev-nextcloud` / `deploy-dev-roundcube` CI flakes caused by
  PgBouncer serving a stale cached login error after a tenant DB was dropped and
  recreated (CI pipeline #1746). PgBouncer pools are keyed on (database, user)
  and only clear a cached `database ... does not exist (server_login_retry)`
  failure on the next successful server login for that exact pool; with two
  PgBouncer replicas behind one ClusterIP, db-init succeeding (as `postgres`, a
  different pool, possibly a different replica) proved nothing about the pool
  the app then used — the Nextcloud install Job burned its whole backoff on the
  cached error, and Roundcube's container-start `initdb` failed silently,
  leaving an unusable schema and a rollout timeout. Fixes:
  - New `mt_pgbouncer_verify_db` gate (`scripts/lib/common.sh`) runs after
    db-init in `deploy-nextcloud.sh` and `deploy-roundcube.sh`: it connects as
    the app user to the tenant DB via **every** PgBouncer pod IP, retrying past
    the `server_login_retry` window so each poisoned pool is forced to re-login
    and heal. If a pod still can't serve the pool it fails the deploy loudly at
    that point, naming the pod, instead of three steps later with a mystery
    SQLSTATE.
  - Roundcube's schema verification now requires the `session` table (the exact
    relation the readiness probe checks) in addition to the
    `system.roundcube-version` marker, so a partially-built schema can no longer
    pass verification and then wedge the readiness gate. On dev pool tenants a
    partial schema that `initdb --update` cannot converge is reset
    (`DROP SCHEMA public CASCADE` + full re-init); prod still fails loudly
    rather than auto-wiping.
- ACME DNS-01 challenge records accumulated in the shared Cloudflare zone until
  it hit its record quota, wedging cert renewals. cert-manager creates ephemeral
  `_acme-challenge.<name>` TXT records during DNS-01 validation and removes them
  once solved, but a cluster torn down mid-challenge (notably the ephemeral dev
  clusters, which share the same zone as prod) orphans them. Over weeks these
  filled the zone's ~200-record cap; cert-manager then got Cloudflare error
  `81045: Record quota exceeded` and could not create the TXT records for the
  apex/wildcard renewal, which sat `pending` for 42h (caught by the
  `CertificateRenewalStuck` alert, ~29 days before actual expiry). Added an
  hourly `acme-challenge-cleanup` CronJob (namespace `infra-cert-manager`,
  deployed by `deploy_infra`) that prunes `_acme-challenge.*` TXT records older
  than 6h from the infra zone. The age threshold protects in-flight challenges
  (which complete within minutes); deletes are idempotent so running it in more
  than one environment against the shared zone is safe. Scoped to the infra zone
  only — per-tenant zones (which have far fewer records) are not yet swept.
- Cert-expiry alerting was silently dead. The cert-manager `ServiceMonitor`
  was missing the `release: kube-prometheus-stack` label that
  kube-prometheus-stack's Prometheus uses to select ServiceMonitors, so
  `certmanager_certificate_*` metrics were never scraped and the
  `CertificateExpiringSoon` / `CertificateNotReady` alerts had no input data.
  The Blackbox HTTPS endpoint probes were also blind: they traverse Cloudflare
  and measure CF's edge cert (auto-renewed by CF, ~85 days remaining), not our
  origin Let's Encrypt cert. Added the missing label, plus two new alerts on
  metrics that are scraped independently of cert-manager:
  `IngressCertExpiringSoon` (uses `nginx_ingress_controller_ssl_expire_time_seconds`,
  per-host, sourced from the cert the ingress controller is actually serving)
  and `CertificateRenewalStuck` (fires 24h after cert-manager's scheduled
  renewal hasn't happened — catches stuck renewals ~30 days before expiry
  instead of 7).
- Wildcard TLS renewal deadlock: split per-tenant TLS into two Certificates
  (`wildcard-tls` for `*.domain` + `*.internal-domain`, and `apex-tls` for the
  bare apex). cert-manager's ACME scheduler deduplicates challenges by
  `(DNSName, Type)` only — a single Certificate that combines `*.example.com`
  with `example.com` produces two authorizations at the same
  `_acme-challenge.example.com` FQDN and the scheduler will never process the
  second one (cert-manager#8643, behavior is reaffirmed as design intent in
  v1.20). The first issuance can succeed by luck when one authz is cached on
  the Let's Encrypt account; every fresh renewal deadlocks. Splitting the
  Certificate puts each authz on its own Order, sidestepping the dedup. The
  `matrix-wellknown` ingress now references the `apex-tls-${TENANT_NAME}`
  secret.
- deploy-stalwart: force CoreDNS rollout (and node-local-dns DaemonSet, when present) on rewrite change so all replicas converge before the SMTP smoke test runs. Closes the cold-start race where provision-smtp's smoke test resolved `mail.<domain>` to the public LB IP via a lagging CoreDNS replica or a stale node-local cache.
- `pg-metrics-bridge` (both prod clusters) could not rejoin the mesh after
  the #600 sidecar image bump: its auth Secret had held an untagged pre-auth
  key that expired on 2026-03-31, masked by the rotator's tag-based check for
  five months. The next `deploy_infra` mints a `tag:monitoring` key and
  restarts the bridge; the subnet-router Secrets (same dead key, alive only
  thanks to their fixed-name state Secret) are repaired the same way (#613).
- **devbox: secret placeholders that carry a trailing comment were never
  replaced.** `gen_tenant_secrets` in `scripts/devbox` normalized every
  placeholder to the marker `R` and then rewrote it line by line with an
  end-anchored match, but the template documents some placeholders with a
  comment (`encryption_key: "PLACEHOLDER_MAS_ENCRYPTION_KEY_64_HEX"  # openssl
  rand -hex 32`), so those lines end in the comment and kept a literal `"R"`.
  The guard that should have caught it (`grep -qE '(: "?R"?$)|PLACEHOLDER'`) is
  anchored the same way and stayed silent, so `devbox up` failed later, deep in
  `deploy-mas.sh`, with `mas.encryption_key must be 32 bytes, hex-encoded`
  (and `oidc.mas_client_secret` went out empty). Both the rewrite and the guard
  now allow trailing content, and the two MAS fields that
  `apps/deploy-mas.sh` requires at exactly 64 hex characters get 32 random
  bytes instead of the generic 24.
- **devbox: two Docs clients of local-CA HTTPS were never given the CA.**
  `deploy-docs.sh` mounted `mt-local-ca` into the backend container only, so the
  two other consumers that reach a devbox name over TLS failed verification:
  - `docs-yhub` fetches the backend JWKS at `${COLLABORATION_BACKEND_BASE_URL}`
    to authenticate every websocket upgrade. Node answered
    `UNABLE_TO_VERIFY_LEAF_SIGNATURE`, so yhub denied the upgrade with
    `503 Authentication backend is unavailable`: a document's title (plain REST)
    edited while its body (the CRDT over that socket) spun forever. It now gets
    `NODE_EXTRA_CA_CERTS`.
  - `docs-legacy-check` calls `default_storage.exists()` per document, i.e. an
    HTTPS HEAD to the devbox S3 gateway. Its manifest is rendered from
    `docs/migrations-job.yaml` rather than derived from the live backend
    Deployment, so it did not inherit that Deployment's `AWS_CA_BUNDLE` mount.
    An empty box passed (no document, no HEAD); the first created document died
    with a botocore `SSLError` and failed the deploy.
  `mt_local_ca_trust` now accepts Jobs as well as Deployments, since the
  Deployment-only guard was the reason the Job was missed. Neither call is
  reached except under `cluster.edge: local`, so public environments are
  unchanged.

## [0.9.3] - 2026-03-13

### Added
- E2E test for full user onboarding flow (#194)
- Exponential backoff and dead-letter queue for failed iTIP calendar processing (#197)
- Valkey-based tenant pool leasing for parallel CI builds (#181)
- Standalone portal deploy scripts extracted from create_env (#178)

### Changed
- Redirect guests through OIDC login to avoid redundant name prompt (#177)
- Dev environment: remove HPAs, fix replicas, right-size memory requests (#182)
- Bump ejs 4.0.1 → 5.0.1 in admin-portal and account-portal (#172, #173)
- Bump express-rate-limit 8.2.1 → 8.3.0 in admin-portal and account-portal (#170, #171)
- Bump admin-portal to 0.9.4 and account-portal to 0.11.3 (#198)

### Fixed
- Email sharing with existing Keycloak users (#175)
- Guest landing page redirecting to Nextcloud instead of passkey setup (#165)
- Federated sharing causing email share routing failures (#164)
- CI shard-5 email test reliability (#193)
- E2E test user leak via pipeline-scoped prefixes (#179)
- Invite-user E2E cleanup causing stale user accumulation (#174)

## [0.9.2] - 2026-03-07

### Added
- Playwright-based load tests for concurrent browser simulation (#153)

### Changed
- Nextcloud CPU requests configurable through tenant config (#158)

### Fixed
- Calendar invitation emails failing on multi-pod Nextcloud (#163)
- OIDC config job overriding sharebymail enable (#159)
- HPA field manager conflict between Helm SSA and kubectl patch (#160)
- Guest bridge config not persistent across pod restarts (#157)
- Nextcloud HPA scaleDown stabilization window not applied post-deploy (#156)
- Email sharing: re-enabled sharebymail with guest_bridge suppression (#155)
- Invite emails showing "the platform" instead of realm name (#154)

## [0.9.1] - 2026-03-05

### Fixed
- CalDAV Schedule-Reply header to prevent iMIP feedback loop (#150)
- Collabora E2E test: use WebDAV upload instead of filechooser UI (#148)
- Nextcloud upload test cleanup, use WebDAV + Recent view (#149)

### Changed
- Removed CPU limits from all managed pods, bumped low Jitsi CPU requests (#151)

## [0.9.0] - 2026-03-05

### Added
- Nextcloud HPA with configurable scale-down behavior (#130)
- Nextcloud OIDC readiness probe (#143)
- Keyboard shortcuts plugin for Roundcube (#109)
- E2E tests for calendar invitation lifecycle (#107)
- Nextcloud OIDC-only login persistence across pod restarts with smoke tests (#117)
- Docs backend gunicorn workers configurable per tenant (#144)
- HPA alert for docs backend (#134)
- CI `ci-logs` command for build log retrieval

### Fixed
- Collabora WOPI CheckFileInfo routing via internal ingress (#122)
- Nextcloud OIDC login breakage (#143)
- Nextcloud 503 on HPA scale-up by running occ upgrade in before-starting hook (#132)
- Nextcloud theming failure after app installs (#135)
- Nextcloud Helm 4 SSA conflict with chart's built-in HPA (#140)
- Helm 4 SSA conflict: use `--sync-args` instead of `--args` for helmfile sync
- Docs backend crash loop: relaxed probes, added HPA alert (#134)
- Docs backend boto3 version pin (#128)
- PostgreSQL connection exhaustion in dev (#129)
- Guest bridge ECONNRESET by using internal service URL (#121)
- OIDC endpoint timeout handling during Nextcloud login (#116)
- Calendar automation REPLY processing for Nextcloud UI-created events (#147)

### Changed
- Removed CPU limits from all workloads, fixed low CPU requests (#145)
- Increased Vector log collector memory limits to fix OOMKill on busy nodes
- Disabled sharebymail and enforced share security policies (#123)
- Disabled Keycloak brute force protection for dev environment (#137)
- Increased Prometheus memory limits in dev, reduced retention to 7d (#127)
- Hardened CI agent against crash recovery failures (#112)
- Separated CI and local E2E test users to prevent deletion conflicts (#113)

## [0.8.0] - 2026-03-01

Baseline release — platform release versioning introduced.

### Added
- Platform-level `VERSION` file and release version string (`0.8.0-<commit>[-M]`)
- `/version` endpoint on admin and account portals
- `scripts/lib/release.sh` for deploy-time version computation
