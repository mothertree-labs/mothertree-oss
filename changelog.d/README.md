# Changelog fragments

Don't edit `CHANGELOG.md` in a PR. Add one new file here instead:

```
changelog.d/<branch-slug>.<type>.md
```

- **`<branch-slug>`** is your branch name, lowercased, with `/` replaced by `-`. For example, `chore/node-26` becomes `chore-node-26`. Each PR adds its own file, so two PRs never edit the same lines and never conflict.
- **`<type>`** is the [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) section the entry goes under: `added`, `changed`, `deprecated`, `removed`, `fixed` or `security`.

Write the entry exactly as it should appear under that section: one or more top-level `- ` bullets, with indented sub-bullets or continuation lines as needed. Don't add headings, because the release script adds them.

```markdown
- **Node.js 24 → 26** (#876). Portals 0.9.64 / 0.11.71 run on `node:26-alpine`.
  - The CI host's `node_major` is 26; it takes effect when the CI playbook is re-run.
```

If one PR has entries for two sections, write two files, for example `chore-node-26.changed.md` and `chore-node-26.fixed.md`. Pushing more commits to the PR? Edit your own fragment.

Bot PRs (Renovate, Dependabot) don't need a fragment.

The `changelog-check` validate step (`ci/scripts/changelog-check.sh`) fails a PR in two cases:
- a fragment here is malformed;
- the PR edits `CHANGELOG.md` without changing `VERSION`.

## Cutting a release

```bash
scripts/changelog-release 0.10.0      # optional: --date YYYY-MM-DD
git diff                              # review
git commit -am "release: v0.10.0" && git tag v0.10.0
```

The script does the following:
- writes `## [0.10.0] - <date>` with the fragments grouped by section, in the order they were added;
- moves anything still written directly under `## [Unreleased]` into that release;
- deletes the fragments;
- writes `VERSION`.
