- **Node.js 24 → 26** (#876; Active LTS since 2026-10-28, supported to 2029-04).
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
