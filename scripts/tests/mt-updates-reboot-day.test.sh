#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2015  # stub bodies expand at run time; ok||fail is intended
# Unit tests for the weekly reboot night in ansible/tasks/files/mt-updates.sh:
# packages install every day, but a reboot a package requires happens only on
# MT_UPDATES_REBOOT_DAY (ISO weekday, US Pacific). Runs the real script in a
# temp root (MT_UPDATES_ROOT) with apt, logger, shutdown and date stubbed on
# PATH; no root, no apt. Invoked by ci/scripts/shell-unit-tests.sh.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../../ansible/tasks/files/mt-updates.sh"

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
export MT_TEST_CALLS="$TMP/calls"

stub() {  # stub <name> <body>
  printf '#!/usr/bin/env bash\n%s\n' "$2" > "$TMP/bin/$1"
  chmod +x "$TMP/bin/$1"
}
stub apt-get 'echo "apt-get $*" >> "$MT_TEST_CALLS"'
stub apt-cache 'echo " release v=13,o=Debian,a=stable,n=trixie,l=Debian,c=main,b=amd64"'
stub unattended-upgrade 'echo "unattended-upgrade $*" >> "$MT_TEST_CALLS"'
stub logger 'shift 4; echo "log $*" >> "$MT_TEST_CALLS"'
stub shutdown 'echo "shutdown $*" >> "$MT_TEST_CALLS"'
# The script asks for the Pacific weekday; record the TZ it asked with.
stub date 'echo "date TZ=${TZ:-} $*" >> "$MT_TEST_CALLS"; echo "$MT_TEST_DOW"'

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ok: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; [ -f "$MT_TEST_CALLS" ] && sed 's/^/      /' "$MT_TEST_CALLS"; }

# run <dow> <reboot-flag yes|no> [conf overrides...]; sets RC
run() {
  local dow=$1 flag=$2; shift 2
  local root="$TMP/root"
  rm -rf "$root" "$MT_TEST_CALLS"
  mkdir -p "$root/etc/mt-updates.d" "$root/etc/apt/apt.conf.d" "$root/var/run"
  {
    echo "MT_UPDATES_REBOOT=yes"
    echo "MT_UPDATES_REBOOT_DAY=2"
    echo "MT_UPDATES_GUARD_MAX_WAIT=0"
    echo "MT_UPDATES_CHILDREN="
    local kv; for kv in "$@"; do echo "$kv"; done
  } > "$root/etc/mt-updates.conf"
  printf '#!/bin/bash\necho "hook check" >> "$MT_TEST_CALLS"\n' > "$root/etc/mt-updates.d/check"
  # Guard: passes MT_TEST_GUARD_OK_CALLS times, then fails.
  printf '#!/bin/bash\nn=$(grep -c "^hook guard" "$MT_TEST_CALLS" 2>/dev/null || true)\necho "hook guard" >> "$MT_TEST_CALLS"\n[ "${n:-0}" -lt "${MT_TEST_GUARD_OK_CALLS:-99}" ]\n' > "$root/etc/mt-updates.d/guard"
  chmod +x "$root/etc/mt-updates.d/"*
  if [ "$flag" = yes ]; then
    touch "$root/var/run/reboot-required"
    echo linux-image-amd64 > "$root/var/run/reboot-required.pkgs"
  fi
  MT_TEST_DOW=$dow MT_UPDATES_ROOT="$root" PATH="$TMP/bin:$PATH" \
    bash "$SCRIPT" > "$TMP/out" 2>&1
  RC=$?
}
called()     { grep -q -- "$1" "$MT_TEST_CALLS" 2>/dev/null; }
not_called() { ! called "$1"; }

echo "mt-updates weekly reboot night"

run 2 yes
[ "$RC" = 0 ] && called "^shutdown -r" && not_called "hook check" \
  && ok "reboot day + reboot required: reboots" || fail "reboot day + reboot required (rc=$RC)"
called "^date TZ=America/Los_Angeles +%u" \
  && ok "weekday is taken in US Pacific" || fail "weekday not asked in America/Los_Angeles"

run 3 yes
[ "$RC" = 0 ] && not_called "^shutdown" && called "deferred to the weekly reboot night (Tue Pacific)" \
  && called "hook check" && called "^unattended-upgrade" \
  && ok "other day: installs, logs the deferral, runs the check, no reboot" \
  || fail "other day (rc=$RC)"

run 1 yes
[ "$RC" = 0 ] && not_called "^shutdown" \
  && ok "Monday (the night before) does not reboot" || fail "Monday rebooted (rc=$RC)"

run 2 no
[ "$RC" = 0 ] && not_called "^shutdown" && called "hook check" \
  && ok "reboot day, nothing requires a reboot: no reboot" || fail "reboot day without flag (rc=$RC)"

run 2 yes MT_UPDATES_REBOOT=no
[ "$RC" = 0 ] && not_called "^shutdown" \
  && ok "host that never reboots itself: no reboot on the reboot day" || fail "MT_UPDATES_REBOOT=no (rc=$RC)"

run 5 yes MT_UPDATES_REBOOT_DAY=5
[ "$RC" = 0 ] && called "^shutdown -r" \
  && ok "per-host reboot day is honoured" || fail "MT_UPDATES_REBOOT_DAY=5 on Friday (rc=$RC)"

MT_TEST_GUARD_OK_CALLS=1 run 2 yes
[ "$RC" != 0 ] && not_called "^shutdown" && called "the guard fails now; not rebooting" \
  && ok "reboot day, guard fails before the reboot: held back, unit fails" || fail "guard at reboot (rc=$RC)"

run 2 yes MT_UPDATES_REBOOT_DAY=Tue
[ "$RC" != 0 ] && not_called "^unattended-upgrade" && grep -q "ISO weekday 1-7" "$TMP/out" \
  && ok "a non-numeric reboot day fails before anything runs" || fail "MT_UPDATES_REBOOT_DAY=Tue accepted (rc=$RC)"

run 2 yes MT_UPDATES_REBOOT_DAY=
[ "$RC" != 0 ] && not_called "^unattended-upgrade" \
  && ok "an empty reboot day fails before anything runs" || fail "empty MT_UPDATES_REBOOT_DAY accepted (rc=$RC)"

echo "mt-updates-reboot-day: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
