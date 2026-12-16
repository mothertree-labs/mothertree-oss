# Mothertree Project

> **Private config override**: If `config/platform/CLAUDE.private.md` exists (from the private platform submodule), its instructions supplement and take precedence over this file.

Multi-tenant collaboration platform on Kubernetes. Provides Matrix (chat), Docs, Files, Jitsi (video), and Email per tenant.

## Tech Stack

- **Cloud**: Linode (LKE cluster, g6-standard-4, us-lax region, autoscaler min=1 max=5)
- **IaC**: Terraform (workspaces per env) + Ansible (Headscale, PostgreSQL VM, TURN server)
- **K8s Deployment**: Helmfile + Helm charts + raw manifests (apps/manifests/)
- **DNS**: Cloudflare API (A, CNAME, MX, TXT, SRV records)
- **Storage**: PostgreSQL (dedicated external VM per env, connected via Tailscale mesh; PgBouncer in K8s), S3 (Linode Objects, us-lax-1), Redis (per-tenant)
- **Auth**: Keycloak (OIDC, per-tenant realms)
- **Email**: Internet → cluster NodeBalancer:25 → K8s Postfix → per-tenant Stalwart (inbound); tenant Stalwart → AWS SES (outbound, SES Easy DKIM signing)
- **Mesh Network**: Headscale (self-hosted Tailscale control plane) — all VMs and K8s PgBouncer pods join the WireGuard mesh (100.64.0.0/10 CGNAT)
- **Monitoring**: Prometheus + Grafana + AlertManager + Vector (logs)
- **Tools**: helmfile, yq, kubectl, terraform, ansible, gh (GitHub CLI)

## Directory Map

```
config/          Private config submodules (optional, for operators)
  platform/      Container registry, infra sizing, theme overrides, CLAUDE.private.md
  tenants/       Per-tenant configs (domains, databases, S3 buckets, resources)
phase1/          Terraform: LKE cluster, Headscale, PostgreSQL VM, TURN server
modules/         Terraform modules: lke-cluster/, headscale/, postgres-server/, helm-bootstrap/
apps/            Application deployment layer
  helmfile.yaml.gotmpl   Main helmfile (Go-templated, env-aware)
  values/                Base Helm values (all environments)
  environments/dev/      Dev-specific value overrides (.yaml.gotmpl)
  environments/prod/     Prod-specific value overrides (.yaml.gotmpl)
  manifests/             Raw K8s manifests per component
  deploy-*.sh            Per-component deployment scripts
  admin-portal/          Node.js admin app (Express + EJS + OIDC)
scripts/         Orchestration scripts (manage_infra, deploy_infra, create_env)
  lib/             Shared libraries (common.sh, args.sh, config.sh, infra-config.sh, paths.sh, notify.sh)
  build-deploy-vaults.sh   Build encrypted CI deploy vault archives
tenants/         Per-tenant config (or use config/tenants/ submodule)
  .example/      Template for new tenants
ansible/         VM configuration (Headscale, PostgreSQL, TURN/CoTURN)
ci/              CI server (Woodpecker)
  ansible/       CI host configuration (tools, vaults, deploy keys)
  scripts/       CI pipeline scripts (ci-deploy.sh, build-image.sh, lease/release)
devhome/         One-machine dev cluster + CI host: periscope Terraform, box/CI/PG Ansible
.woodpecker/     Woodpecker pipeline definitions
```

## Three-Phase Deployment

1. **`./scripts/manage_infra -e <env>`** — Terraform, DNS, LKE firewall, Ansible (runs locally, requires Tailscale mesh access). Generates `terraform-outputs.<env>.env` after phase1 apply.
2. **`./scripts/deploy_infra -e <env>`** — Shared K8s infra (ingress, certs, PgBouncer, Keycloak, Postfix, monitoring) — CI-able. Requires `terraform-outputs.<env>.env` from step 1.
3. **`./scripts/create_env -e <env> -t <tenant> [--create-alert-user]`** — Tenant apps (Synapse, Element, Docs, Files, Jitsi, Stalwart, Roundcube, Admin Portal) — CI-able

`manage_infra` supports phase selectors: `--phase1`, `--dns`, `--firewall`, `--ansible` (default: all).
`--ansible --limit=<vm>[,<vm>]` (`headscale`, `postgres`, `turn`) configures only those VMs; it is rejected with any other phase.
`--plan` and `--destroy` are phase1-only modifiers.

On initial setup of a new environment, DNS must run after deploy_infra creates the ingress:
```bash
manage_infra -e <env> --phase1          # Create cluster, Headscale, PG VM, TURN
deploy_infra -e <env>                   # Deploy K8s infra (creates ingress LB, PgBouncer)
manage_infra -e <env> --dns             # Create DNS records (needs LB IP)
manage_infra -e <env> --firewall --ansible  # Firewall rules + configure VMs via Ansible
```

Sub-scripts are fully self-contained and independently runnable:
```bash
./apps/deploy-docs.sh -e dev -t example
./apps/deploy-stalwart.sh -e prod -t acme
```

## CI/CD (Woodpecker)

Woodpecker CI runs on the **devhome** box: one machine that hosts the CI server (`devhome-ci`, a VM-like container configured by `ci/ansible/playbook.yml`), the dev-class k3s test cluster `devhome`, and its PostgreSQL. A small public "periscope" node forwards traffic to it over the tailnet. See `devhome/README.md` for the architecture and bring-up, and `ci/RUNBOOK.md` for operations. All pipeline files are in `.woodpecker/`. The required status check is `ci/woodpecker-devhome/pr/mothertree-build`.

**PR pipeline** (devhome):
```
validate ─────────────┐
build-images ──────────┤  (starts immediately, parallel with validate)
ci-lease ──────────────┤
ensure-dev-cluster ────┤  → only checks the devhome k3s API answers (the cluster is permanent)
e2e-setup ─────────────┤
deploy-dev-* ──────────┤  → deploy the leased tenant to devhome (prep, then per-app steps in parallel)
                       │
           e2e-shard-1..10  → Playwright tests against freshly deployed code
                       │
               ci-release   → release Valkey lease + cleanup KC users
                       │
           mothertree-build → gate (required status check)
```

The dev deploy steps take their env from `MT_CI_DEV_ENV` (`devhome`, a Woodpecker global env var set on the CI host). One pool slot only (`CI_POOL_SLOTS=pool1`), so PR pipelines run one at a time.

**Main merge pipeline** (prod): the same DAG runs again (dev deploy + e2e on the merged code), then after the gate:
```
deploy-prod → deploy_infra -e prod + create_env -e prod -t <all tenants>
```
The devhome box therefore holds the prod deploy vault password. Pushing to main while deploy-prod runs cancels it.

**Secrets architecture**:
- Kubeconfigs, terraform outputs, and tenant secrets are stored as **Ansible Vault-encrypted archives committed in the `config/platform` submodule** (`config/platform/ci/deploy-vault-{devhome,prod}.vault`). The deploy scripts decrypt **from the cloned committed copy** — so a merged vault change deploys on the next pipeline run with no operator reprovision (GitHub issue #463), as long as the `config/platform` pointer is bumped. A missing committed vault is a hard error.
- Decrypted into temp dirs at build time, cleaned up on exit
- Private config submodules cloned via GitHub PAT (fine-grained, read-only) **before** vault decryption (the committed vault lives inside `config/platform`)
- Woodpecker secret `deploy_vault_password` holds the prod vault password; dev-class vaults (devhome) are opened with the dev password provisioned to the host as `dev-vault-pass` (see `DEV_VAULT_ACCESS.md`). `ci_decrypt_vault` tries both for dev-class envs.
- Build vaults with `scripts/build-deploy-vaults.sh` (uses `lpass` for vault password)

**Key files**: `ci/scripts/ci-deploy.sh` / `ci-deploy-app.sh` (deploy wrappers), `.woodpecker/deploy-dev-*.yaml`, `.woodpecker/deploy-prod.yaml`, `ci/ansible/playbook.yml` (CI host provisioning), `devhome/` (the box, periscope and cluster), `scripts/build-deploy-vaults.sh` (vault assembly)

## Namespace Conventions

- `infra-*` — Shared infrastructure: `infra-ingress`, `infra-ingress-internal`, `infra-cert-manager`, `infra-db`, `infra-auth`, `infra-monitoring`, `infra-mail`
- `tn-<tenant>-*` — Per-tenant: `tn-<tenant>-matrix`, `tn-<tenant>-docs`, `tn-<tenant>-files`, `tn-<tenant>-jitsi`, `tn-<tenant>-mail`, `tn-<tenant>-webmail`, `tn-<tenant>-admin`

## DNS Patterns

- **Prod**: `matrix.example.com`, `mail.example.com`, `lb2.prod.example.com`
- **Dev**: `matrix.dev.example.com`, `mail.dev.example.com`, `lb1.dev.example.com`
- **Prod internal**: `grafana.prod.example.com`, `prometheus.prod.example.com` (prefix is `prod`, NOT `internal`)
- **Dev internal**: `grafana.internal.dev.example.com`, `prometheus.internal.dev.example.com` (prefix is `internal.dev`)
- Tenant subdomains CNAME to `lb2.prod.example.com` (prod) or `lb1.{env_label}.example.com` (dev)
- `env_dns_label`: empty string for prod, `"dev"` for dev

## Tenant Config Structure

Each tenant has a config directory (either `config/tenants/<name>/` or `tenants/<name>/`) with `{env}.config.yaml` sections:
- `tenant` (name, display_name, env)
- `dns` (domain, subdomains, env_dns_label, cookie_domain)
- `keycloak` (realm name)
- `smtp` (domain)
- `database` (docs_db, nextcloud_db, stalwart_db, roundcube_db)
- `s3` (bucket_prefix, per-service buckets, cluster)
- `resources` (min/max replicas, memory/cpu per component)
- `features` (jitsi_enabled, mail_enabled, webmail_enabled, admin_portal_enabled, calendar_enabled)

Secrets in `{env}.secrets.yaml`: linode/cloudflare tokens, DB passwords, OIDC client secrets, S3 keys, DKIM keys, Jitsi JWT, alertbot token.

See `tenants/.example/` for a complete template.

## Config Path Resolution

Scripts use `scripts/lib/paths.sh` to locate config files, supporting two layouts:
1. **Submodule layout**: `config/tenants/`, `config/platform/project.conf`, `config/platform/infra/`
2. **Legacy flat layout**: `tenants/`, `project.conf`, `infra/*.config.yaml`

The resolution is automatic — if the submodule layout exists, it's preferred. Otherwise falls back to flat layout.

## Helmfile Structure

**File**: `apps/helmfile.yaml.gotmpl` — environments: dev, prod

**Tiers**: `tier=system` (infra components), `tier=infra` (Keycloak), `tier=apps` (tenant apps)

Deploy with labels: `helmfile -e <env> -l name=<release> sync`

## Script Architecture

All scripts use shared libraries in `scripts/lib/`:
- **`scripts/lib/common.sh`** — Shared utilities: `print_status`, `print_error`, `poll_pod_ready`, `dump_pod_diagnostics`, etc.
- **`scripts/lib/args.sh`** — CLI argument parser: `mt_parse_args "$@"` sets `MT_ENV`, `MT_TENANT`, `MT_NESTING_LEVEL`
- **`scripts/lib/config.sh`** — Tenant config loader: `mt_load_tenant_config` loads all config/secrets from YAML and exports env vars
- **`scripts/lib/infra-config.sh`** — Infrastructure config loader: `mt_load_infra_config` for `deploy_infra`
- **`scripts/lib/paths.sh`** — Config path resolution: `_mt_resolve_tenants_dir`, `_mt_resolve_project_conf`, `_mt_resolve_infra_config`
- **`scripts/lib/notify.sh`** — Deploy notification hooks

Every sub-script follows this pattern:
```bash
source "${REPO_ROOT}/scripts/lib/common.sh"
source "${REPO_ROOT}/scripts/lib/args.sh"
mt_parse_args "$@"
source "${REPO_ROOT}/scripts/lib/config.sh"
mt_load_tenant_config
```

## Conditional Restart System (mt_apply / mt_restart_if_changed)

Deploy scripts use `mt_apply` (wraps `kubectl apply`, runs a server-side `kubectl diff` of the same manifest first and flags a change only when the live object actually differs or is absent) and `mt_restart_if_changed` (only does `kubectl rollout restart` when a change was flagged) to avoid restarting pods unnecessarily during deploys. This prevents disrupting active Jitsi calls, document editing sessions, and user login sessions.

**Why diff, not the apply output**: client-side `kubectl apply` prints "configured" whenever it *sends* a patch, even one the API server turns into a no-op — every Secret rendered by `kubectl create --dry-run=client -o yaml` (`creationTimestamp: null`), every `stringData` Secret, and any manifest whose quantities the server normalises (`cpu: 2000m` → `2`). Grepping that word made Ollama (1.3 GB model re-pull from S3), Jitsi Prosody, Roundcube, both portals and Open WebUI restart on every deploy. `kubectl diff` output is discarded (it would print Secret data into logs); if diff itself cannot run (rc > 1) `mt_apply` warns and falls back to the output grep, which only ever over-restarts. Unit tests: `scripts/lib/tests/mt-apply.test.sh`.

**Per-component tracking**: Jitsi and Admin Portal use separate trackers for different components. For example, a web-config change won't restart Prosody, and an admin-portal image change won't restart Redis. The tracking is scoped via `mt_reset_change_tracker` calls between component groups, with dependency flags like `_jitsi_secrets_changed` carried forward.

**Debugging deploy issues**: If a service isn't picking up new config after a deploy, the conditional restart system may be the cause. A ConfigMap/Secret applied with plain `kubectl apply` (not `mt_apply`) is invisible to the tracker; a `mt_apply` line followed by "No config changes detected" means the server-side diff found the live object identical. To force a restart, run `kubectl rollout restart <resource> -n <namespace>` manually. A "kubectl diff unavailable" warning in a deploy log means detection fell back to the output grep for that resource. Detection is stateless: if a deploy applied a changed Secret and died before its `mt_restart_if_changed`, the next deploy sees no difference and will not restart the consumer — restart it by hand.

**When modifying deploy scripts**: If you add a new ConfigMap or Secret that a pod depends on, make sure its `kubectl apply` is wrapped with `mt_apply` so changes are tracked. If you add it with plain `kubectl apply`, config changes won't trigger a pod restart. `mt_apply` needs a `-f` source (file, `-` for stdin, or `<(...)`); it reads the manifest once and feeds it to both diff and apply. Never pipe into or out of it (`gen | mt_apply kubectl apply -f -` and `mt_apply … | tee` both run it in a subshell and lose the flag; use `-f <(gen)`, a heredoc, or a redirect instead — `scripts/lib/tests/mt-apply-callsites.test.sh` fails CI on either shape) and only pass flags both `kubectl diff` and `kubectl apply` accept. An empty manifest is rejected (rc 2), and `mt_restart_if_changed` does not restart a target whose rollout is already in flight (the pods it is creating start after the config apply, so they already have it).

## Key Env Vars (set by config.sh)

`MT_ENV`, `MT_TENANT`, `KUBECONFIG`, `NS_MATRIX`, `NS_FILES`, `NS_INGRESS`, `NS_AUTH`, `NS_DB`, `NS_MONITORING`, `MATRIX_HOST`, `JITSI_HOST`, `FILES_HOST`, `AUTH_HOST`, `TENANT_DOMAIN`, `TENANT_ENV_DNS_LABEL`, `INFRA_DOMAIN`, `PG_HOST` (points to PgBouncer in-cluster, not the external PG VM directly), `S3_CLUSTER`, `RELEASE_VERSION`

## Build/Test Commands

- **Developer box (local k3d, plain clone)**: `scripts/devbox doctor|init|up|build|deploy|e2e|shell` — env `devbox`, `cluster.edge: local` (deploy scripts skip Cloudflare/ACME/Headscale and log "edge local: …"), config in gitignored `.devbox/`, local mkcert CA. Default profile: portals + Matrix + Docs with an in-cluster S3 gateway (versitygw); the tenant keys `s3.endpoint`, `s3.internal_endpoint` and `s3.addressing_style` default to Linode everywhere else. `--profile full` adds Files, mail (outside addresses land in an in-cluster Mailpit; `mail.smtp_relay` may name a cluster Service only on `edge: local`), webmail, Jitsi, calendar and the magic-link login; `--profile everything [--llm-model M]` adds Office (Collabora) and the LLM chat (Ollama pulls the model itself, no S3 model cache). `devbox e2e` exports `E2E_DISABLED_FEATURES` so specs for switched-off features skip (`e2e/helpers/features.ts`; unset in CI). Upstream images come through pull-through caches that survive `down`/`nuke` (`scripts/devbox cache`). A nightly CI job (`.woodpecker/devbox-drift.yaml`) builds the minimal box and runs the login spec. See `docs/devbox.md`.
- **Admin Portal**: `cd apps/admin-portal && npm install && npm start`
- **Terraform**: `cd phase1 && terraform init && terraform plan`
- **Helmfile lint**: `cd apps && helmfile -e dev lint`
- **Check pods**: `kubectl --kubeconfig=kubeconfig.<env>.yaml get pods -A`
- **Test email**: `./scripts/test-email-system -e dev -t example`
- **Check health**: `./scripts/check-health -e dev [-t example]`
- **Verify endpoints**: `./scripts/verify-endpoints -e dev -t example`
- **Keycloak theme (browser, no cluster)**: `ci/scripts/keycloak-theme-test.sh` — boots the pinned Keycloak image with `apps/themes/platform` mounted and runs `e2e/keycloak-theme/` (clicks the real passkey-registration button); `KEYCLOAK_IMAGE=quay.io/keycloak/keycloak:<tag>` tries a candidate version. Runs in `validate`, so every Keycloak bump PR re-checks the theme.

## Mandatory OSS Compliance Check on Commits

**IMPORTANT**: Before EVERY `git commit`, you MUST:

1. **Run the `oss-compliance` agent** via the Task tool to scan all staged changes
2. **If CRITICAL or HIGH findings exist**: Alert the user with the full findings list and ask whether to abort or continue. Use `AskUserQuestion` with options: "Abort and fix issues" / "Continue anyway"
3. **If clean**: Proceed with the commit

This ensures no real tenant domains, personal info, hardcoded credentials, or private registry references leak into git history. The main repo is **public** — only `config/` submodules contain private content. See `.claude/agents/oss-compliance.md` for the full compliance model.

Never skip this step, even if the changes seem trivial.

## Mandatory Security Review on PR Operations

**IMPORTANT**: Before EVERY PR creation (`gh pr create`) or PR update push (`git push` to an existing PR branch), you MUST:

1. **Run ALL THREE agents** via the Task tool: `oss-compliance`, `security-reviewer`, AND `version-bump`
2. **If CRITICAL or HIGH findings exist from either compliance/security agent**: Alert the user in the terminal with the full findings list and ask whether to abort or continue. Use `AskUserQuestion` with options: "Abort and fix issues" / "Continue anyway"
3. **The `version-bump` agent** will automatically bump portal versions and stage/commit if needed — no user prompt required
4. **For new PRs**: Include both the OSS compliance and security review output in the PR body under `## OSS Compliance Review` and `## Security Review` sections
5. **For PR updates**: Post both review outputs as a comment on the existing PR using `gh pr comment`
6. **If no issues found**: Include clean confirmations in the PR body/comment

Never skip this step, even if the changes seem trivial.

## Fail Fast — Never Silently Skip

**CRITICAL**: Scripts must fail immediately and loudly when a required value is missing. Never silently skip logic because an env var, secret, or parameter is empty/null/unset.

- Use `: "${VAR:?error message}"` for required env vars
- `set -euo pipefail` — the `u` flag catches unset variables
- When a guard check determines a feature should run, **validate its required inputs and fail if missing** — don't make the entire feature optional by wrapping it in an existence check
- Security-critical paths (locking, auth, encryption) must NEVER be optional
- The only exception is truly optional features (e.g., SES relay credentials). But if a feature is expected to run, its inputs are required.

## DNS Safety Rules

- **NEVER modify the base domain DNS record.** The base domain is a CNAME pointing to an external website. The `create_env` script must not create A/CNAME records for the bare domain.
- Records managed by `manage_infra --dns` (via `scripts/manage-dns.sh`) should not be duplicated or overridden by `create_env`. Managed records include: base domain CNAME, LB A record (`lb2.prod` / `lb1.<label>`), `mail` A record, MX, SPF, DKIM, DMARC, TURN SRV.
- The `create_env` script manages per-tenant CNAME records (subdomains like `matrix`, `element`, `docs`, etc.) and tenant-specific email DNS records only.

## Troubleshooting

- **Tailscale connectivity issues**: If K8s pods can't reach the PostgreSQL VM, check that the PgBouncer pod's Tailscale sidecar is connected to the Headscale mesh. Verify with `tailscale status` inside the sidecar.
- **Tailscale sidecar `authkey expired` / `machineAuthorized=false` / untagged node**: the sidecar's auth Secret holds a dead or untagged pre-auth key. Run `./scripts/check-tailscale-keys -e <env>` for a per-Secret verdict and `--rotate` to mint tagged keys through the Headscale API and restart the sidecars. Pod pre-auth keys are never stored in the vaults — the deploy scripts mint them (`tailscale.rotator_api_key` is the only Tailscale secret they need) and the `tailscale-key-rotator` CronJob re-verifies every Secret daily.
- **PgBouncer SCRAM-SHA-256**: PgBouncer requires `auth_type = scram-sha-256` to match PostgreSQL's default. If auth fails, check that `userlist.txt` has the correct SCRAM hashes, not plaintext passwords.
- **Stale SSH host keys**: If Ansible fails with SSH errors against a VM that was rebuilt, remove the old key: `ssh-keygen -R <ip>`, then re-run `manage_infra --ansible`.

## Release Versioning

The platform has a root `VERSION` file (semver, e.g. `0.8.0`) and a deploy-time release string computed by `scripts/lib/release.sh`:

- **Format**: `<version>-<short-hash>[-M]` — e.g. `0.8.0-ab292eb` (clean) or `0.8.0-ab292eb-M` (dirty/modified)
- **Env var**: `RELEASE_VERSION` — exported by `_mt_load_release_version`, injected into portal containers
- **Endpoint**: `GET /version` on admin and account portals — returns `{ version, environment }` (public, no auth)
- **Changelog**: `CHANGELOG.md` in repo root, [Keep a Changelog](https://keepachangelog.com/) format.

**A PR never edits `CHANGELOG.md`.** Add a new file `changelog.d/<branch-slug>.<type>.md` instead:
- `<branch-slug>` is the branch name with `/` → `-`;
- `<type>` is one of `added`, `changed`, `deprecated`, `removed`, `fixed` or `security`;
- the body is the entry's `- ` bullets exactly as they should appear under that section, with no headings.

Every PR adds its own file, so two PRs never conflict. They used to conflict on nearly every second merge, because each one inserted at the top of `[Unreleased]`. The `changelog-check` validate step fails malformed fragments and any `CHANGELOG.md` edit that doesn't also change `VERSION`. See `changelog.d/README.md`.

To cut a release: run `scripts/changelog-release <version>`. It folds the fragments into `CHANGELOG.md`, deletes them and writes `VERSION`. Review the diff, commit, then tag `v<version>`.

## Dependency Updates (Dependabot + Renovate)

Two bots, split by what each can parse — never let them overlap or you get duplicate PRs:

- **Dependabot** (`.github/dependabot.yml`): npm (portals, calendar-automation), Terraform, and the three portal/roundcube Dockerfiles (which feed `dependabot-version-bump.yml`).
- **Renovate** (`renovate.json5`): everything Dependabot cannot see — image tags in `apps/values/`, `apps/manifests/**/*.yaml{,.tpl,.gotmpl}`, `docs/`, heredocs in `apps/deploy-*.sh`, helmfile chart versions, Ansible pins (Headscale, Woodpecker), the Keycloak magic-link jar, Pandoc, and GitHub Actions. Regex-based on purpose: the YAML parsers choke on `{{ }}` / `${VAR}`.

Policy: **every minor/patch/digest bump lands in ONE weekly PR** (Wednesday) on branch `renovate/weekly-batch` — each PR costs a full dev deploy plus 10 e2e shards, so PR count is the cost driver. **Major bumps only appear on the Dependency Dashboard issue and need a checkbox**, then open as their own PR. The named groups (`keycloak`, `jitsi`, `docs-impress`, `nextcloud`, `llm`, `tailscale-mesh`) still bind their majors in lock-step. The batching rules must stay **last** in `packageRules` — the last matching rule wins, which is what lets the batch override those groups for non-majors.

If one bump in the batch is bad, do **not** push a revert to the PR: Renovate stops updating a branch someone else committed to. Add a temporary `allowedVersions` rule for that package (placed before the batching rules, like the keycloak-magic-link hold for #845 was) and Renovate rebuilds the batch without it. **Every such hold needs a re-eval date and a tracking issue in its comment**: `allowedVersions` also hides the package from the Dependency Dashboard, so an undated hold silently suppresses that package's security updates forever.

**When adding a pinned image or version anywhere**, keep it as a literal `image: repo/name:tag` line (or `repository:`/`tag:` pair) so Renovate sees it. If a new file lives outside the paths above, extend `managerFilePatterns`. Validate with `npx --yes --package renovate@44 -- renovate-config-validator --strict` — **pin the major**: an unpinned `npx` may resolve a cached older major (e.g. 37.x), which predates `managerFilePatterns` and reports 7 bogus `Invalid configuration option` errors against a perfectly valid config.

The validator is **not** sufficient on its own. It logs `RE2 not usable, falling back to RegExp` and so never exercises the RE2 engine hosted Renovate actually compiles `matchStrings` with — the blind spot behind #553, where a lookahead halted Renovate entirely. Also check every new `matchString` under a Rust-regex engine (same feature class as RE2), e.g.
`rg -U -o '<pattern>' <file>` — no lookahead, lookbehind, or backreferences.

## Important Notes

- Kubeconfig files: `kubeconfig.prod.yaml`, `kubeconfig.dev.yaml` (at repo root)
- **prod's Headscale is `headscale-prod` (us-lax) in the `prod` Terraform workspace**, but keeps the hostname `hs-prod-eu.<infra-domain>`: every tailnet client has that ControlURL persisted, so never rename it or delete that DNS record (prod's PgBouncer→PostgreSQL path, the key rotator and CI mesh access depend on it). Tailscale clients do **not** follow a DNS change of the control host promptly (their dnscache keeps dialling the last good IP), so moving it again needs the old IP to keep answering, e.g. a TCP relay, until no client connects to it. prod-eu (nl-ams) is fully retired: its relay box and Terraform workspace are gone.
- Secrets files are gitignored — use `.example` files as templates
- Postfix image: `boky/postfix:5.2.1` (inbound MX dispatch only; OpenDKIM sidecar was removed in step 2 PR-4, outbound DKIM signing is delegated to AWS SES Easy DKIM)
- Keycloak image: `quay.io/keycloak/keycloak:26.8.2` (the pin lives in `apps/values/keycloak-codecentric.yaml`; Renovate moves it, so check there)
- DKIM selector: `default` (e.g., `default._domainkey.example.com`)
- **Stalwart is v1** (`apps/manifests/stalwart/stalwart-v1.yaml.tpl`, migrated from 0.15 in #715). Its settings are code: `scripts/lib/stalwart-v1-plan.sh` renders a plan that a Job applies through the management API, so change settings there, not by hand through the API (the next deploy overwrites whatever the plan covers). Manage accounts, domains and lists via JMAP with `scripts/lib/stalwart-jmap.py`; the 0.15 REST API (`/api/principal`) is gone. Users log in via OIDC only (no internal directory); app passwords are per-account v1 objects. A tenant still on 0.15 is migrated by `deploy-stalwart.sh` itself (`scripts/lib/stalwart-v1.sh`; prod needs `STALWART_MIGRATE_CONFIRM=yes`).
- Stalwart ports are unique per tenant (hostPort mapping): SMTPS 465xx, Submission 587xx, IMAPS 993x
- PostgreSQL runs on a dedicated external Linode VM per environment, connected to the K8s cluster via the Headscale/Tailscale WireGuard mesh. K8s pods connect through PgBouncer (in `infra-db` namespace) which has a Tailscale sidecar. `PG_HOST` points to `pgbouncer.infra-db.svc.cluster.local`.
