#!/usr/bin/env bash
# Changelog fragments: shared helpers for ci/scripts/changelog-check.sh and
# scripts/changelog-release.
#
# A PR never edits CHANGELOG.md. It adds one file to changelog.d/ instead:
#
#   changelog.d/<slug>.<type>.md
#     slug  the branch name, lowercased, with / replaced by -  (unique per PR,
#           so two PRs never touch the same file and never conflict)
#     type  added | changed | deprecated | removed | fixed | security
#           (the Keep a Changelog section the entry belongs to)
#
# The file holds the entry exactly as it will appear under that section: one or
# more top-level "- " bullets, with indented sub-bullets or continuation lines.
# No headings. scripts/changelog-release folds every fragment into CHANGELOG.md
# when a release is cut and deletes them.

MT_CHANGELOG_TYPES="added changed deprecated removed fixed security"

# Print each problem with the fragments in <dir> on stdout, one per line.
# Returns 1 if there was any, 0 if all fragments are valid (or there are none).
mt_changelog_validate_fragments() {
  local dir="${1:?usage: mt_changelog_validate_fragments <dir>}" f base first bad=0
  [ -d "$dir" ] || return 0
  for f in "$dir"/*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    base=$(basename "$f")
    [ "$base" = README.md ] && continue
    # Regular files only: a symlink would let the release script copy any file
    # on the releaser's machine into CHANGELOG.md, and a FIFO/device would hang.
    if [ -L "$f" ] || ! [ -f "$f" ]; then
      printf '%q: must be a regular file (no symlinks or directories)\n' "$base"; bad=1; continue
    fi
    if ! [[ "$base" =~ ^[a-z0-9][a-z0-9._-]*\.(added|changed|deprecated|removed|fixed|security)\.md$ ]]; then
      printf '%q: name must be <slug>.<type>.md, type one of: %s\n' "$base" "$MT_CHANGELOG_TYPES"; bad=1; continue
    fi
    first=$(grep -m1 -v '^[[:space:]]*$' "$f" || true)
    if [ -z "$first" ]; then
      echo "$base: empty"; bad=1; continue
    fi
    if [[ "$first" != "- "* ]]; then
      echo "$base: must start with a top-level \"- \" bullet"; bad=1
    fi
    if grep -qE '^#' "$f"; then
      echo "$base: headings are not allowed (the release script adds the section headings)"; bad=1
    fi
  done
  return "$bad"
}

# Print the fragments of <type> in <dir>, oldest first by the time git first
# saw them (falling back to name order for untracked files), so the released
# section reads in merge order.
_mt_changelog_fragments_of_type() {
  local dir="$1" type="$2" f ts
  for f in "$dir"/*."$type".md; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    ts=$(git -C "$dir" log --diff-filter=A --format=%ct -1 -- "$(basename "$f")" 2>/dev/null || true)
    printf '%s\t%s\n' "${ts:-9999999999}" "$f"
  done | sort -t$'\t' -k1,1n -k2,2 | cut -f2-
}

# Render the release block for <version> <date> from the fragments in <dir>,
# with Keep a Changelog section headings in the standard order.
mt_changelog_render_release() {
  local dir="$1" version="$2" date="$3" type title f any
  printf '## [%s] - %s\n' "$version" "$date"
  for type in $MT_CHANGELOG_TYPES; do
    any=""
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      if [ -z "$any" ]; then
        title="$(printf '%s' "${type:0:1}" | tr '[:lower:]' '[:upper:]')${type:1}"
        printf '\n### %s\n' "$title"
        any=1
      fi
      # Trim leading/trailing blank lines of each fragment.
      awk 'NF{p=1} p' "$f" | awk '{a[NR]=$0} NF{n=NR} END{for(i=1;i<=n;i++)print a[i]}'
    done < <(_mt_changelog_fragments_of_type "$dir" "$type")
  done
}
