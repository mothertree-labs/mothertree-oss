#!/bin/bash
# mt-updates: install every pending update from every apt origin this host
# has, once a day. A reboot a package asked for waits for the weekly reboot
# night (MT_UPDATES_REBOOT_DAY, Pacific): the flag file stays until then, so
# that night's run reboots for everything installed during the week.
#
# Managed by Ansible (ansible/tasks/unattended-upgrades.yml); runs from
# mt-updates.timer at the host's window (Pacific time). Settings and hooks:
#
#   /etc/mt-updates.conf        MT_UPDATES_REBOOT (yes|no),
#                               MT_UPDATES_REBOOT_DAY (ISO weekday 1-7, US
#                               Pacific, the only day this host reboots),
#                               MT_UPDATES_GUARD_MAX_WAIT (seconds),
#                               MT_UPDATES_CHILDREN (docker containers this
#                               host updates first, e.g. devhome's VM-like
#                               containers, which have no timer of their own)
#   /etc/mt-updates.d/guard     must exit 0 before anything starts; retried
#                               every minute up to MT_UPDATES_GUARD_MAX_WAIT,
#                               then the day is SKIPPED (unit fails, visible
#                               in `systemctl --failed` and the journal)
#   /etc/mt-updates.d/pre       runs after the guard, before any upgrade
#   /etc/mt-updates.d/post      runs at the end whatever happened, unless the
#                               host reboots (a boot restarts everything anyway)
#   /etc/mt-updates.d/check     health check after the upgrade; failing it
#                               fails the unit and blocks the reboot
#
# Origins are NOT a fixed list: every run rewrites
# /etc/apt/apt.conf.d/51mothertree-origins from `apt-cache policy`, so a repo
# added later is followed from its first day. What must not move on its own
# is excluded by name (Package-Blacklist in 50mothertree-unattended) or by an
# apt pin (/etc/apt/preferences.d), never by leaving an origin out.
#
#   mt-updates                 the daily run (guard, upgrade, reboot on
#                              the reboot day)
#   mt-updates --no-guard      the same without the guard (a parent host
#                              drives this container and already waited)
#   mt-updates --write-origins only regenerate the origins file
set -euo pipefail

# MT_UPDATES_ROOT is empty on a host; the unit test
# (scripts/tests/mt-updates-reboot-day.test.sh) points it at a temp tree.
ROOT="${MT_UPDATES_ROOT:-}"
CONF=$ROOT/etc/mt-updates.conf
HOOKS=$ROOT/etc/mt-updates.d
ORIGINS_FILE=$ROOT/etc/apt/apt.conf.d/51mothertree-origins
REBOOT_FLAG=$ROOT/var/run/reboot-required

# shellcheck source=/dev/null
. "$CONF"
: "${MT_UPDATES_REBOOT:?MT_UPDATES_REBOOT must be set in $CONF}"
: "${MT_UPDATES_GUARD_MAX_WAIT:?MT_UPDATES_GUARD_MAX_WAIT must be set in $CONF}"
: "${MT_UPDATES_REBOOT_DAY:?MT_UPDATES_REBOOT_DAY must be set in $CONF}"
case "$MT_UPDATES_REBOOT_DAY" in
  [1-7]) ;;
  *) echo "MT_UPDATES_REBOOT_DAY must be an ISO weekday 1-7, got '$MT_UPDATES_REBOOT_DAY'" >&2; exit 1 ;;
esac
MT_UPDATES_CHILDREN="${MT_UPDATES_CHILDREN:-}"

log() {  # log <priority> <message>
  logger -t mt-updates -p "user.$1" -- "$2"
  echo "[$1] $2"
}

# ISO weekday (1 = Monday) in US Pacific, whatever the host's own timezone.
# Every window is 03:00-04:15 Pacific and the guard waits at most a few
# hours, so day 2 (Tuesday) is the night between Monday and Tuesday.
pacific_weekday() {
  TZ=America/Los_Angeles date +%u
}

weekday_name() {  # weekday_name <1-7>
  local names=(Mon Tue Wed Thu Fri Sat Sun)
  echo "${names[$(($1 - 1))]}"
}

hook() {  # hook <name>: run it if installed
  [ -x "$HOOKS/$1" ] || return 0
  "$HOOKS/$1"
}

write_origins() {
  # One Origins-Pattern per (origin, archive) from apt-cache policy; codename
  # when the repo has no archive (Tailscale, cloudflared). `a=now` is dpkg's
  # own status, not a repo.
  local tmp patterns
  patterns=$(apt-cache policy | sed -n 's/^ *release //p' | awk -F, '
    {
      o = ""; a = ""; n = ""
      for (i = 1; i <= NF; i++) {
        split($i, kv, "=")
        if (kv[1] == "o") o = substr($i, 3)
        else if (kv[1] == "a") a = substr($i, 3)
        else if (kv[1] == "n") n = substr($i, 3)
      }
      if (o == "" || a == "now") next
      if (a != "") print "origin=" o ",archive=" a
      else if (n != "") print "origin=" o ",codename=" n
    }' | sort -u)
  [ -n "$patterns" ] || { log err "apt-cache policy listed no origins"; return 1; }
  # Values come from each repo's Release file and are written into apt
  # config: drop anything that could break out of the quoted string.
  local bad
  bad=$(grep -v -E '^origin=[A-Za-z0-9 ._+:~/-]+,(archive|codename)=[A-Za-z0-9._+:~/-]+$' <<<"$patterns" || true)
  if [ -n "$bad" ]; then
    log warning "ignoring origins with unexpected characters: $(tr '\n' ' ' <<<"$bad")"
    patterns=$(grep -E '^origin=[A-Za-z0-9 ._+:~/-]+,(archive|codename)=[A-Za-z0-9._+:~/-]+$' <<<"$patterns" || true)
  fi
  tmp=$(mktemp)
  {
    echo "// Generated by mt-updates from apt-cache policy: every origin this host has."
    echo "Unattended-Upgrade::Origins-Pattern {"
    while IFS= read -r p; do printf '    "%s";\n' "$p"; done <<<"$patterns"
    echo "};"
  } >"$tmp"
  chmod 0644 "$tmp"
  mv "$tmp" "$ORIGINS_FILE"
}

apt_update() {
  local i
  for i in 1 2 3; do
    apt-get -q update && return 0
    log warning "apt-get update failed (attempt $i)"
    sleep 30
  done
  return 1
}

if [ "${1:-}" = "--write-origins" ]; then
  write_origins
  exit 0
fi

if [ "${1:-}" != "--no-guard" ] && [ -x "$HOOKS/guard" ]; then
  waited=0
  until "$HOOKS/guard"; do
    if [ "$waited" -ge "$MT_UPDATES_GUARD_MAX_WAIT" ]; then
      log err "SKIPPED: guard still failing after ${waited}s; no updates installed today"
      exit 1
    fi
    sleep 60
    waited=$((waited + 60))
  done
fi

rc=0
rebooting=no
finish() {
  if [ "$rebooting" = no ]; then
    hook post || { log err "post hook failed"; rc=1; }
  fi
  if [ "$rc" -eq 0 ]; then log info "done"; else log err "FAILED (see journalctl -u mt-updates)"; fi
  exit "$rc"
}
trap finish EXIT

hook pre || { log err "pre hook failed; not upgrading"; rc=1; exit; }

for c in $MT_UPDATES_CHILDREN; do
  log info "updating container $c"
  docker exec "$c" /usr/local/sbin/mt-updates --no-guard || { log err "container $c: update failed"; rc=1; }
done

apt_update || { log err "apt-get update failed 3 times"; rc=1; exit; }
write_origins || { rc=1; exit; }
unattended-upgrade -v || { log err "unattended-upgrade exited non-zero"; rc=1; }

if [ -f "$REBOOT_FLAG.pkgs" ] || [ -f "$REBOOT_FLAG" ]; then
  pkgs=$(tr '\n' ' ' <"$REBOOT_FLAG.pkgs" 2>/dev/null || true)
  if [ "$MT_UPDATES_REBOOT" != yes ]; then
    log notice "reboot required (${pkgs:-unknown}) but this host does not reboot itself"
  elif [ "$rc" -ne 0 ]; then
    log err "reboot required (${pkgs:-unknown}) but held back: this run failed"
  elif [ "$(pacific_weekday)" != "$MT_UPDATES_REBOOT_DAY" ]; then
    log notice "reboot required (${pkgs:-unknown}); deferred to the weekly reboot night ($(weekday_name "$MT_UPDATES_REBOOT_DAY") Pacific)"
  elif ! hook guard; then
    log err "reboot required (${pkgs:-unknown}) but the guard fails now; not rebooting"
    rc=1
  else
    log notice "rebooting in 1 minute: required by ${pkgs:-unknown}"
    rebooting=yes
    shutdown -r +1 "mt-updates: reboot required by ${pkgs:-updated packages}"
    exit
  fi
fi

hook check || { log err "health check failed after upgrade"; rc=1; }
