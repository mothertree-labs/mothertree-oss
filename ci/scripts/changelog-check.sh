#!/usr/bin/env bash
# Changelog fragments policy (validate step, every PR and main push):
#
#   1. Every file in changelog.d/ is a valid fragment (scripts/lib/changelog.sh).
#   2. A change must not edit CHANGELOG.md directly unless it also changes
#      VERSION, i.e. it is a release cut by scripts/changelog-release.
#
# Why: every PR used to add its entry at the top of "## [Unreleased]", the
# same lines every other open PR was editing, so nearly every second merge
# conflicted in CHANGELOG.md. A fragment is a new file named after its branch,
# so two PRs never touch the same file.
#
# A fragment is not required: bot PRs (Renovate, Dependabot) do not add one.
#
# Usage: ci/scripts/changelog-check.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=SCRIPTDIR/../../scripts/lib/changelog.sh
source "${REPO_ROOT}/scripts/lib/changelog.sh"
cd "$REPO_ROOT"

echo "--- :memo: Checking changelog fragments"
FAIL=0

if ! problems=$(mt_changelog_validate_fragments changelog.d); then
  echo "^^^ +++"
  echo "ERROR: invalid changelog fragment(s) in changelog.d/:"
  printf '  %s\n' "$problems"
  echo "See changelog.d/README.md."
  FAIL=1
fi

# --depth=1 only on a clone that is already shallow (Woodpecker's): on a
# developer's full clone it would make the whole repository shallow.
FETCH_DEPTH=""
[ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = true ] && FETCH_DEPTH="--depth=1"

# Same base-ref logic as ci/scripts/version-check.sh.
if [ -n "${MT_CHANGELOG_BASE_REF:-}" ]; then
  BASE_REF="$MT_CHANGELOG_BASE_REF"          # tests
elif [ -n "${CI_COMMIT_TARGET_BRANCH:-}" ]; then
  git fetch origin "${CI_COMMIT_TARGET_BRANCH}" $FETCH_DEPTH 2>/dev/null || true
  BASE_REF="origin/${CI_COMMIT_TARGET_BRANCH}"
elif [ "${CI_COMMIT_BRANCH:-}" = "main" ]; then
  # Woodpecker's clone is shallow (depth 1), so HEAD~1 is not there: deepen it
  # by one commit first. Without this the diff fails and, failing closed, the
  # step blocked the main pipeline and with it deploy-prod (pipeline 275).
  git rev-parse -q --verify 'HEAD~1^{commit}' >/dev/null \
    || git fetch -q --deepen=1 origin || true
  BASE_REF="HEAD~1"
else
  git fetch origin main $FETCH_DEPTH 2>/dev/null || true
  BASE_REF="origin/main"
fi
echo "Base ref: ${BASE_REF}"

# Fail closed: a diff that cannot be computed is an error, not "no changes".
if ! CHANGED=$(git diff --name-only "${BASE_REF}...HEAD" 2>/dev/null) \
   && ! CHANGED=$(git diff --name-only "${BASE_REF}" HEAD); then
  echo "ERROR: cannot diff against ${BASE_REF}"
  exit 1
fi

if grep -qxF CHANGELOG.md <<<"$CHANGED" && ! grep -qxF VERSION <<<"$CHANGED"; then
  echo "^^^ +++"
  echo "ERROR: this change edits CHANGELOG.md directly."
  echo "Add your entry as a new file changelog.d/<branch-slug>.<type>.md instead"
  echo "(type: ${MT_CHANGELOG_TYPES// / | }); see changelog.d/README.md."
  echo "Only a release (scripts/changelog-release, which also changes VERSION)"
  echo "edits CHANGELOG.md."
  FAIL=1
fi

[ "$FAIL" -eq 0 ] || exit 1
echo "Changelog fragments OK"
