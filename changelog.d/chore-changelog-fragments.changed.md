- **Changelog entries are now fragments in `changelog.d/`**, so PRs no longer
  conflict in `CHANGELOG.md`.
  - Every PR used to add its entry at the top of `## [Unreleased]`, the same
    lines every other open PR was editing, so nearly every second merge
    conflicted there.
  - A PR now adds `changelog.d/<branch-slug>.<type>.md`.
  - `scripts/changelog-release <version>` folds the fragments into
    `CHANGELOG.md` when a release is cut, deletes them and writes `VERSION`.
  - A new validate step, `changelog-check`, rejects malformed fragments and
    any direct edit of `CHANGELOG.md` that doesn't also change `VERSION`.
  - See `changelog.d/README.md`.
