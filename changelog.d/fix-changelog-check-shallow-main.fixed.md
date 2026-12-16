- **`changelog-check` no longer fails every push to main.** Woodpecker's
  clone is shallow, so `HEAD~1` did not exist. The check could not compute
  its diff and, failing closed, failed `validate`, which skipped
  `deploy-prod` (pipeline 275, for #876 and #877). The check now deepens the
  clone by one commit before diffing. A new test covers a `--depth=1` clone.
