#!/usr/bin/env bash
# Unit tests for the tag:periscope ACL wiring:
#
#   _mt_load_headscale_periscope   (scripts/lib/infra-config.sh)
#   ansible/templates/headscale-acl-policy.json.j2   (rendered with Jinja2,
#     which ships with ansible-core on the CI host)
#
#   scripts/tests/headscale-acl-policy.test.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TEMPLATE="$REPO_ROOT/ansible/templates/headscale-acl-policy.json.j2"
TEST_TMP=$(mktemp -d)
trap 'rm -rf "$TEST_TMP"' EXIT

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); echo "FAIL: $*" >&2; }
check() { local desc="$1"; shift; if "$@"; then ok; else fail "$desc"; fi; }

command -v yq >/dev/null || { echo "FAIL: yq is required" >&2; exit 1; }
python3 -c 'import jinja2' 2>/dev/null || { echo "FAIL: python3 with jinja2 is required (ansible-core provides it)" >&2; exit 1; }

# ── _mt_load_headscale_periscope ──────────────────────────────────────────
# load <yaml> -> "ip|tcp|udp" on stdout, or non-zero (the loader exits 1).
load() {
  printf '%s\n' "$1" > "$TEST_TMP/infra.yaml"
  (
    # shellcheck source=../lib/infra-config.sh
    source "$REPO_ROOT/scripts/lib/infra-config.sh"
    _mt_load_headscale_periscope "$TEST_TMP/infra.yaml" 2>/dev/null
    printf '%s|%s|%s' "$HEADSCALE_PERISCOPE_BOX_IP" "$HEADSCALE_PERISCOPE_TCP_PORTS" "$HEADSCALE_PERISCOPE_UDP_PORTS"
  )
}
fails() { ! load "$1" >/dev/null; }

check "no block: no rule" test "$(load 'headscale: {url: x}')" = "||"
check "no headscale section: no rule" test "$(load 'cluster: {}')" = "||"
check "full block" test "$(load 'headscale: {periscope: {box_ip: 100.64.0.50, tcp_ports: [80, 443, 25], udp_ports: [31000]}}')" \
  = "100.64.0.50|[80,443,25]|[31000]"
check "quoted ports become numbers" test "$(load 'headscale: {periscope: {box_ip: 100.64.0.50, tcp_ports: ["80", "0443"], udp_ports: []}}')" \
  = "100.64.0.50|[80,443]|[]"
check "empty periscope key fails" fails 'headscale: {periscope: null}'
check "scalar periscope fails"    fails 'headscale: {periscope: yes}'
check "missing box_ip fails"      fails 'headscale: {periscope: {tcp_ports: [80], udp_ports: []}}'
check "public box_ip fails"       fails 'headscale: {periscope: {box_ip: 1.2.3.4, tcp_ports: [80], udp_ports: []}}'
check "missing udp_ports fails"   fails 'headscale: {periscope: {box_ip: 100.64.0.50, tcp_ports: [80]}}'
check "scalar tcp_ports fails"    fails 'headscale: {periscope: {box_ip: 100.64.0.50, tcp_ports: 80, udp_ports: []}}'
check "empty tcp_ports fails"     fails 'headscale: {periscope: {box_ip: 100.64.0.50, tcp_ports: [], udp_ports: []}}'
check "port range fails"          fails 'headscale: {periscope: {box_ip: 100.64.0.50, tcp_ports: ["80-90"], udp_ports: []}}'
check "port 0 fails"              fails 'headscale: {periscope: {box_ip: 100.64.0.50, tcp_ports: [0], udp_ports: []}}'
check "port 70000 fails"          fails 'headscale: {periscope: {box_ip: 100.64.0.50, tcp_ports: [70000], udp_ports: []}}'

# ── the rendered ACL ──────────────────────────────────────────────────────
# render <json vars> -> the policy on stdout (must be valid JSON)
render() {
  python3 - "$TEMPLATE" "$1" <<'PY'
import json, sys, jinja2
env = jinja2.Environment(loader=jinja2.FileSystemLoader("/"), undefined=jinja2.StrictUndefined,
                         extensions=["jinja2.ext.do"])
env.filters["bool"] = lambda v: str(v).lower() in ("1", "true", "yes", "on")
out = env.get_template(sys.argv[1]).render(**json.loads(sys.argv[2]))
print(json.dumps(json.loads(out)))
PY
}
# periscope_rules <policy> -> the tag:periscope rules, one "proto dst" per line
periscope_rules() {
  python3 -c 'import json,sys
for r in json.load(sys.stdin)["acls"]:
    if "tag:periscope" in r["src"]: print(r.get("proto", "-"), " ".join(r["dst"]))' <<<"$1"
}

prod=$(render '{}')
check "prod: tag:periscope is owned" test "$(yq -p=json '.tagOwners["tag:periscope"][0]' <<<"$prod")" = "group:admins"
check "prod: no tag:periscope rule" test -z "$(periscope_rules "$prod")"
check "prod: no tag:developer rule" test "$(yq -p=json '[.acls[] | select(.src[0] == "tag:developer")] | length' <<<"$prod")" = 0

devhome=$(render '{"headscale_developer_access": true, "loki_internal_ip": "10.0.0.9",
  "headscale_periscope_box_ip": "100.64.0.50",
  "headscale_periscope_tcp_ports": [80, 443, 25], "headscale_periscope_udp_ports": [31000]}')
check "periscope: tcp + udp rules to the box only" test "$(periscope_rules "$devhome")" \
  = $'tcp 100.64.0.50:80,443,25\nudp 100.64.0.50:31000'
check "periscope: no rule grants tag:periscope *:*" test -z "$(periscope_rules "$devhome" | grep -F '*:*')"

tcp_only=$(render '{"headscale_periscope_box_ip": "100.64.0.50",
  "headscale_periscope_tcp_ports": [443], "headscale_periscope_udp_ports": []}')
check "periscope: no udp ports, no udp rule" test "$(periscope_rules "$tcp_only")" = "tcp 100.64.0.50:443"

echo "headscale-acl-policy: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
