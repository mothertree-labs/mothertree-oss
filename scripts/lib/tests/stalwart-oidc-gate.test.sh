#!/usr/bin/env bash
# Unit tests for mt_stalwart_v1_oidc_gate (scripts/lib/stalwart-v1.sh): the
# gate checks only Stalwart pods that are staying. A pod of the old
# ReplicaSet that is still inside its termination grace period (phase Running,
# deletionTimestamp set) failed prod deploy #241 (2026-12-09). Runs against a
# fake kubectl written below; no cluster needed. Invoked by
# ci/scripts/shell-unit-tests.sh.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../common.sh
source "$HERE/../common.sh"
# shellcheck source=../stalwart-v1.sh
source "$HERE/../stalwart-v1.sh"

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
export MT_TEST_CALLS="$TMP/calls"
export NS_MAIL=tn-example-mail AUTH_HOST=auth.example.com TENANT_KEYCLOAK_REALM=example
ISSUER="https://auth.example.com/realms/example"
export ISSUER

# Fake kubectl. MT_TEST_SCENARIO picks the cluster state:
#   pods      space-separated "name:state" where state is
#             ok        staying, discovery answers
#             dying     deletionTimestamp set, exec returns nothing
#             late      listed as staying, then starts terminating (exec empty)
#             broken    staying, discovery fails
#             logfail   staying, discovery answers, startup log has a failed fetch
#   MT_TEST_GET_FAILS=1    `get pods -o json` fails
#   MT_TEST_LOOKUP_FAILS=1 the per-pod lookup (`get pod/x`) fails
cat > "$TMP/bin/kubectl" <<'FAKE'
#!/usr/bin/env bash
set -u
printf '%s\n' "kubectl $*" >> "$MT_TEST_CALLS"
state_of() { local p; for p in $MT_TEST_PODS; do [ "${p%%:*}" = "$1" ] && { echo "${p#*:}"; return; }; done; echo none; }
case " $* " in
    *" get pods "*"-o json "*)
        [ "${MT_TEST_GET_FAILS:-0}" = 1 ] && { echo "error: the server is unavailable" >&2; exit 1; }
        printf '{"items":['; sep=""
        for p in $MT_TEST_PODS; do
            n=${p%%:*}; s=${p#*:}; dt=null
            [ "$s" = dying ] && dt='"2026-12-09T22:33:59Z"'
            printf '%s{"metadata":{"name":"%s","deletionTimestamp":%s}}' "$sep" "$n" "$dt"; sep=,
        done
        printf ']}\n'; exit 0 ;;
    *" get pods "*"-o name "*)   # what a phase selector alone returns: dying pods too
        for p in $MT_TEST_PODS; do echo "pod/${p%%:*}"; done; exit 0 ;;
    *" exec "*)
        pod=""; for a in "$@"; do case "$a" in pod/*) pod=${a#pod/} ;; esac; done
        case "$(state_of "$pod")" in
            ok|logfail) printf '{"issuer":"%s"}\n' "$ISSUER" ;;
            broken)     exit 22 ;;
            *)          exit 1 ;;
        esac
        exit 0 ;;
    *" logs "*)
        pod=""; for a in "$@"; do case "$a" in pod/*) pod=${a#pod/} ;; esac; done
        [ "$(state_of "$pod")" = logfail ] && echo "Metadata fetch from https://auth failed"
        echo "started"; exit 0 ;;
    *" get "*"--ignore-not-found"*)
        [ "${MT_TEST_LOOKUP_FAILS:-0}" = 1 ] && { echo "error: the server is unavailable" >&2; exit 1; }
        pod=""; for a in "$@"; do case "$a" in pod/*) pod=${a#pod/} ;; esac; done
        case "$(state_of "$pod")" in
            none)       ;;                                   # NotFound → empty
            dying|late) printf '%s|2026-12-09T22:33:59Z' "$pod" ;;
            *)          printf '%s|' "$pod" ;;
        esac
        exit 0 ;;
    *" rollout restart "*) echo "MT_TEST_RESTARTED" >> "$MT_TEST_CALLS"; exit 0 ;;
    *" rollout status "*)  exit 0 ;;
esac
echo "fake kubectl: unscripted: $*" >&2; exit 99
FAKE
chmod +x "$TMP/bin/kubectl"
export PATH="$TMP/bin:$PATH"

PASS=0; FAIL=0
scenario() { export MT_TEST_PODS="$1"; unset MT_TEST_GET_FAILS MT_TEST_LOOKUP_FAILS; : > "$MT_TEST_CALLS"; }
check() {  # check <description> <expected> <actual>
    if [ "$2" = "$3" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $1: expected [$2] got [$3]"; fi
}
count_calls() { grep -c -- "$1" "$MT_TEST_CALLS" || true; }
gate() { mt_stalwart_v1_oidc_gate >/dev/null 2>&1; }

# The #241 case: two new pods fine, the old one still terminating.
scenario "new1:ok new2:ok old:dying"
gate; check "terminating old pod is ignored: rc" 0 "$?"
check "terminating old pod is never exec'd" 0 "$(count_calls 'exec .*pod/old ')"
check "both new pods checked" 2 "$(count_calls ' exec ')"

scenario "new1:ok new2:ok"
gate; check "all healthy: rc" 0 "$?"
check "all healthy: no restart" 0 "$(count_calls MT_TEST_RESTARTED)"

scenario "new1:ok new2:broken"
gate; check "staying pod without discovery fails: rc" 1 "$?"

scenario "new1:ok new2:late"
gate; check "pod that starts terminating mid-check is skipped: rc" 0 "$?"

scenario "new1:ok new2:broken"
export MT_TEST_LOOKUP_FAILS=1
gate; check "failed lookup is not 'leaving': rc" 1 "$?"

scenario "old:dying"
gate; check "only terminating pods: rc" 1 "$?"

scenario ""
gate; check "no pods at all: rc" 1 "$?"

scenario "new1:ok"
export MT_TEST_GET_FAILS=1
gate; check "pod list fails: rc" 1 "$?"

scenario "new1:logfail"
gate; check "failed startup fetch persists after restart: rc" 1 "$?"
check "failed startup fetch: restarted once" 1 "$(count_calls MT_TEST_RESTARTED)"

echo "stalwart-oidc-gate: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
