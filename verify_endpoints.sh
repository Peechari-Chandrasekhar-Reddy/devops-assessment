#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# verify_endpoints.sh
# Validates all services via the ALB.
#
# Usage:
#   ./verify_endpoints.sh
#   ./verify_endpoints.sh <custom-alb-dns>
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

# Default ALB from this deployment
ALB_DNS="${1:-platform-alb-1795714639.us-east-1.elb.amazonaws.com}"
BASE="http://${ALB_DNS}"
FAILURES=0

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'
ok()   { echo -e "  ${GREEN}✔${NC}  $*"; }
fail() { echo -e "  ${RED}✘${NC}  $*"; FAILURES=$((FAILURES+1)); }
info() { echo -e "  ${CYAN}→${NC}  $*"; }

check() {
  local label="$1" url="$2" expected="${3:-200}" match="${4:-}"
  info "GET ${url}"
  HTTP=$(curl -s -o /tmp/vfy.txt -w "%{http_code}" \
    --connect-timeout 10 --max-time 20 "$url" 2>/dev/null || echo "000")
  BODY=$(cat /tmp/vfy.txt 2>/dev/null || echo "")
  if [[ "$HTTP" != "$expected" ]]; then
    fail "${label} — expected HTTP ${expected}, got HTTP ${HTTP}"
    return
  fi
  if [[ -n "$match" ]] && ! echo "$BODY" | grep -q "$match"; then
    fail "${label} — HTTP ${HTTP} but missing '${match}'"
    echo "     Body: ${BODY:0:200}"
    return
  fi
  ok "${label} — HTTP ${HTTP}"
  [[ -n "$BODY" ]] && echo "     $(echo "$BODY" | tr -d '\n' | cut -c1-120)"
  echo ""
}

echo ""
echo -e "${BOLD}${YELLOW}════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${YELLOW} Endpoint Verification  ·  $(date -u '+%Y-%m-%d %H:%M:%S UTC')${NC}"
echo -e "${BOLD}${YELLOW} ALB: ${ALB_DNS}${NC}"
echo -e "${BOLD}${YELLOW}════════════════════════════════════════════════════════${NC}"

echo ""
echo -e "${CYAN}── Service A  (default → :5000) ─────────────────────────${NC}"
check "service-a  /health"  "${BASE}/health"   200  "healthy"
check "service-a  /"        "${BASE}/"          200  "service-a"
check "service-a  /info"    "${BASE}/info"      200  "service-a"

echo ""
echo -e "${CYAN}── Service B  (/service-b → :5001) ──────────────────────${NC}"
check "service-b  /health"  "${BASE}/service-b/health"  200  "healthy"
check "service-b  /"        "${BASE}/service-b/"         200  "service-b"
check "service-b  /info"    "${BASE}/service-b/info"     200  "service-b"

echo ""
echo -e "${BOLD}${YELLOW}════════════════════════════════════════════════════════${NC}"
if [[ "$FAILURES" -eq 0 ]]; then
  echo -e " ${GREEN}${BOLD}✔  All checks passed.${NC}"
else
  echo -e " ${RED}${BOLD}✘  ${FAILURES} check(s) failed.${NC}"
fi
echo -e "${BOLD}${YELLOW}════════════════════════════════════════════════════════${NC}"
echo ""
exit "$FAILURES"
