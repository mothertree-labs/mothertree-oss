#!/usr/bin/env bash
# shellcheck disable=SC2015  # ok||fail is intended
# Unit tests for changelog fragments: scripts/changelog-release and
# ci/scripts/changelog-check.sh, in throwaway git repos. No network.
# Invoked by ci/scripts/shell-unit-tests.sh.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
RELEASE="$ROOT/scripts/changelog-release"
CHECK="$ROOT/ci/scripts/changelog-check.sh"

# The suite runs inside Woodpecker PR pipelines, whose CI_COMMIT_* variables
# would otherwise steer changelog-check onto the PR path in every case.
unset CI_COMMIT_TARGET_BRANCH CI_COMMIT_BRANCH MT_CHANGELOG_BASE_REF

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ok: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

# A minimal copy of the repo layout the scripts expect.
new_repo() {
  local d="$TMP/$1"
  mkdir -p "$d/scripts/lib" "$d/ci/scripts" "$d/changelog.d"
  cp "$ROOT/scripts/lib/changelog.sh" "$d/scripts/lib/"
  cp "$RELEASE" "$d/scripts/"
  cp "$CHECK" "$d/ci/scripts/"
  printf '# README\n' > "$d/changelog.d/README.md"
  printf '0.1.0\n' > "$d/VERSION"
  cat > "$d/CHANGELOG.md" <<'EOF'
# Changelog

## [Unreleased]

## [0.1.0] - 2026-01-01

### Added
- First.
EOF
  git -C "$d" init -q -b main && git -C "$d" add -A && git -C "$d" commit -qm init
  echo "$d"
}

echo "== release"
R=$(new_repo rel)
printf -- '- Older change.\n  - with `a\\.b` detail\n' > "$R/changelog.d/a-first.changed.md"
git -C "$R" add -A && GIT_COMMITTER_DATE="2026-02-01T00:00:00Z" git -C "$R" commit -qm f1
printf -- '- Newer change.\n' > "$R/changelog.d/0-second.changed.md"
printf -- '- A fix.\n' > "$R/changelog.d/b.fixed.md"
git -C "$R" add -A && GIT_COMMITTER_DATE="2026-03-01T00:00:00Z" git -C "$R" commit -qm f2
out=$("$R/scripts/changelog-release" 0.2.0 --date 2026-04-01 2>&1) && ok "release runs" || fail "release runs: $out"
expected='# Changelog

## [Unreleased]

## [0.2.0] - 2026-04-01

### Changed
- Older change.
  - with `a\.b` detail
- Newer change.

### Fixed
- A fix.

## [0.1.0] - 2026-01-01

### Added
- First.'
[ "$(cat "$R/CHANGELOG.md")" = "$expected" ] && ok "CHANGELOG has the release block, sections ordered, merge order, backslash kept" \
  || { fail "CHANGELOG content"; diff <(echo "$expected") "$R/CHANGELOG.md"; }
[ "$(cat "$R/VERSION")" = 0.2.0 ] && ok "VERSION written" || fail "VERSION written"
[ "$(find "$R/changelog.d" -type f | wc -l | tr -d ' ')" = 1 ] && ok "fragments deleted, README kept" || fail "fragments deleted"
"$R/scripts/changelog-release" 0.2.0 >/dev/null 2>&1 && fail "re-releasing 0.2.0 refused" || ok "re-releasing 0.2.0 refused"
"$R/scripts/changelog-release" 0.3.0 >/dev/null 2>&1 && fail "empty release refused" || ok "empty release refused"
"$R/scripts/changelog-release" v0.3 >/dev/null 2>&1 && fail "bad version refused" || ok "bad version refused"

echo "== legacy [Unreleased] body moves into the release"
R=$(new_repo legacy)
python3 - "$R/CHANGELOG.md" <<'PY'
import sys; p=sys.argv[1]; s=open(p).read()
s=s.replace("## [Unreleased]\n","## [Unreleased]\n\n### Changed\n- Legacy entry.\n")
open(p,"w").write(s)
PY
printf -- '- Fragment entry.\n' > "$R/changelog.d/x.added.md"
"$R/scripts/changelog-release" 0.2.0 --date 2026-04-01 >/dev/null 2>&1 || fail "legacy release runs"
got=$(awk '/^## \[Unreleased\]/{f=1} /^## \[0.1.0\]/{f=0} f' "$R/CHANGELOG.md")
want='## [Unreleased]

## [0.2.0] - 2026-04-01

### Added
- Fragment entry.

### Changed
- Legacy entry.'
[ "$got" = "$want" ] && ok "legacy body after the fragments, [Unreleased] left empty" \
  || { fail "legacy body"; diff <(echo "$want") <(echo "$got"); }

echo "== fragment validation"
R=$(new_repo val)
for bad in "Bad Name.changed.md" "x.feature.md" "x.changed.txt"; do
  printf -- '- e\n' > "$R/changelog.d/$bad"
  "$R/scripts/changelog-release" 0.2.0 >/dev/null 2>&1 && fail "refuses $bad" || ok "refuses $bad"
  rm -f "$R/changelog.d/$bad"
done
printf '### Changed\n- e\n' > "$R/changelog.d/x.changed.md"
"$R/scripts/changelog-release" 0.2.0 >/dev/null 2>&1 && fail "refuses a heading" || ok "refuses a heading"
printf 'Just prose.\n' > "$R/changelog.d/x.changed.md"
"$R/scripts/changelog-release" 0.2.0 >/dev/null 2>&1 && fail "refuses a non-bullet" || ok "refuses a non-bullet"
: > "$R/changelog.d/x.changed.md"
"$R/scripts/changelog-release" 0.2.0 >/dev/null 2>&1 && fail "refuses an empty fragment" || ok "refuses an empty fragment"
rm -f "$R/changelog.d/x.changed.md"
printf -- '- looks like a fragment\n' > "$TMP/outside.txt"
ln -s "$TMP/outside.txt" "$R/changelog.d/x.changed.md"
"$R/scripts/changelog-release" 0.2.0 >/dev/null 2>&1 && fail "refuses a symlinked fragment" || ok "refuses a symlinked fragment"
grep -q "looks like a fragment" "$R/CHANGELOG.md" && fail "symlink target not copied" || ok "symlink target not copied"
rm -f "$R/changelog.d/x.changed.md"
ln -s "$TMP/does-not-exist" "$R/changelog.d/y.changed.md"
(source "$R/scripts/lib/changelog.sh"; mt_changelog_validate_fragments "$R/changelog.d" >/dev/null) \
  && fail "refuses a dangling symlink" || ok "refuses a dangling symlink"
rm -f "$R/changelog.d/y.changed.md"
mkdir "$R/changelog.d/d.changed.md"
"$R/scripts/changelog-release" 0.2.0 >/dev/null 2>&1 && fail "refuses a directory" || ok "refuses a directory"
rmdir "$R/changelog.d/d.changed.md"

echo "== changelog-check"
R=$(new_repo chk)
base=$(git -C "$R" rev-parse HEAD)
check() { (cd "$R" && MT_CHANGELOG_BASE_REF="$base" ci/scripts/changelog-check.sh >/dev/null 2>&1); }
git -C "$R" switch -qc feat
printf -- '- Fine.\n' > "$R/changelog.d/feat.changed.md"; git -C "$R" add -A; git -C "$R" commit -qm frag
check && ok "fragment-only PR passes" || fail "fragment-only PR passes"
printf -- '- direct\n' >> "$R/CHANGELOG.md"; git -C "$R" commit -qam direct
check && fail "direct CHANGELOG edit fails" || ok "direct CHANGELOG edit fails"
printf '0.2.0\n' > "$R/VERSION"; git -C "$R" commit -qam release
check && ok "CHANGELOG edit with VERSION (release) passes" || fail "release passes"
printf 'nope\n' > "$R/changelog.d/feat.fixed.md"; git -C "$R" add -A; git -C "$R" commit -qm bad
check && fail "malformed fragment fails" || ok "malformed fragment fails"
(cd "$R" && MT_CHANGELOG_BASE_REF=no-such-ref ci/scripts/changelog-check.sh >/dev/null 2>&1) \
  && fail "undiffable base fails closed" || ok "undiffable base fails closed"

echo "== changelog-check on a shallow main clone (Woodpecker push pipeline)"
R=$(new_repo shallow)
printf -- '- Fine.\n' > "$R/changelog.d/x.changed.md"; git -C "$R" add -A; git -C "$R" commit -qm frag
S="$TMP/shallow-clone"; git clone -q --depth=1 "file://$R" "$S"
git -C "$S" rev-parse -q --verify 'HEAD~1^{commit}' >/dev/null && fail "fixture is shallow" || ok "fixture is shallow (no HEAD~1)"
(cd "$S" && env -u CI_COMMIT_TARGET_BRANCH -u MT_CHANGELOG_BASE_REF CI_COMMIT_BRANCH=main ci/scripts/changelog-check.sh >/dev/null 2>&1) \
  && ok "main push passes in a shallow clone" || fail "main push passes in a shallow clone"
printf -- '- direct\n' >> "$R/CHANGELOG.md"; git -C "$R" commit -qam direct
S2="$TMP/shallow-clone2"; git clone -q --depth=1 "file://$R" "$S2"
(cd "$S2" && env -u CI_COMMIT_TARGET_BRANCH -u MT_CHANGELOG_BASE_REF CI_COMMIT_BRANCH=main ci/scripts/changelog-check.sh >/dev/null 2>&1) \
  && fail "main push with a direct CHANGELOG edit fails in a shallow clone" || ok "main push with a direct CHANGELOG edit fails in a shallow clone"

echo "== changelog-check run locally leaves a full clone full"
# It used to fetch origin/main with --depth=1 everywhere, which turned a
# developer's checkout shallow (`git pull` then failed: unrelated histories).
F="$TMP/full-clone"; git clone -q "file://$R" "$F"
git -C "$F" switch -qc feat
printf -- '- Local.\n' > "$F/changelog.d/feat.changed.md"; git -C "$F" add -A; git -C "$F" commit -qm local
(cd "$F" && ci/scripts/changelog-check.sh >/dev/null 2>&1) \
  && ok "feature branch passes locally" || fail "feature branch passes locally"
[ "$(git -C "$F" rev-parse --is-shallow-repository)" = false ] \
  && ok "full clone stays full" || fail "full clone stays full (check made it shallow)"

echo "== this repo's own changelog.d/ is valid"
# shellcheck source=SCRIPTDIR/../lib/changelog.sh
source "$ROOT/scripts/lib/changelog.sh"
probs=$(mt_changelog_validate_fragments "$ROOT/changelog.d") && ok "repo fragments valid" || fail "repo fragments: $probs"

echo "changelog tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
