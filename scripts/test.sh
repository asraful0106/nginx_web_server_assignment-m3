#!/usr/bin/env bash
# =============================================================
#  test.sh — Verify all parts of the Nginx setup
#  Run as: bash scripts/test.sh
# =============================================================
set -euo pipefail

GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; NC='\033[0m'

PASS=0; FAIL=0

check() {
  local desc="$1"; local expected="$2"; local actual="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo -e "  ${GREEN}[PASS]${NC} $desc (got: $actual)"
    ((PASS++))
  else
    echo -e "  ${RED}[FAIL]${NC} $desc (expected: $expected, got: $actual)"
    ((FAIL++))
  fi
}

echo ""
echo -e "${CYAN}━━━ Running Nginx SSL Setup Tests ━━━${NC}"
echo ""

# --- 1. Nginx config syntax ---
echo "[ Part 5 ] nginx -t config test"
if nginx -t &>/dev/null; then
  echo -e "  ${GREEN}[PASS]${NC} nginx -t passed"
  ((PASS++))
else
  echo -e "  ${RED}[FAIL]${NC} nginx -t failed"
  ((FAIL++))
fi

# --- 2. Nginx service running ---
echo ""
echo "[ Part 1 ] Nginx service status"
STATUS=$(systemctl is-active nginx 2>/dev/null || echo "inactive")
check "Nginx is active" "active" "$STATUS"

# --- 3. SSL cert exists ---
echo ""
echo "[ Part 2 ] SSL certificate files"
[[ -f /etc/nginx/ssl/selfsigned.crt ]] && \
  echo -e "  ${GREEN}[PASS]${NC} /etc/nginx/ssl/selfsigned.crt exists" && ((PASS++)) || \
  { echo -e "  ${RED}[FAIL]${NC} selfsigned.crt missing"; ((FAIL++)); }

[[ -f /etc/nginx/ssl/selfsigned.key ]] && \
  echo -e "  ${GREEN}[PASS]${NC} /etc/nginx/ssl/selfsigned.key exists" && ((PASS++)) || \
  { echo -e "  ${RED}[FAIL]${NC} selfsigned.key missing"; ((FAIL++)); }

# --- 4. Web root ---
echo ""
echo "[ Part 1 ] Web root"
[[ -f /var/www/secure-app/index.html ]] && \
  echo -e "  ${GREEN}[PASS]${NC} /var/www/secure-app/index.html exists" && ((PASS++)) || \
  { echo -e "  ${RED}[FAIL]${NC} index.html missing"; ((FAIL++)); }

# --- 5. HTTP → HTTPS redirect ---
echo ""
echo "[ Part 3 ] HTTP → HTTPS redirect (port 80 → 443)"
HTTP=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 http://localhost/ 2>/dev/null || echo "000")
check "HTTP returns 301 redirect" "301" "$HTTP"

# --- 6. HTTPS static site ---
echo ""
echo "[ Part 3 ] HTTPS static site (port 443)"
HTTPS=$(curl -sk -o /dev/null -w "%{http_code}" --max-time 5 https://localhost/ 2>/dev/null || echo "000")
check "HTTPS returns 200 OK" "200" "$HTTPS"

# --- 7. Backend running ---
echo ""
echo "[ Part 4 ] Backend server (port 3000)"
BACKEND_DIRECT=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 http://127.0.0.1:3000/health 2>/dev/null || echo "000")
check "Backend /health returns 200" "200" "$BACKEND_DIRECT"

# --- 8. Reverse proxy ---
echo ""
echo "[ Part 4 ] Reverse proxy /api/ → port 3000"
PROXY=$(curl -sk -o /dev/null -w "%{http_code}" --max-time 5 https://localhost/api/health 2>/dev/null || echo "000")
check "Reverse proxy returns 200" "200" "$PROXY"

# --- 9. Backend /info headers ---
echo ""
echo "[ Part 4 ] Proxy header forwarding (X-Real-IP)"
INFO=$(curl -sk --max-time 5 https://localhost/api/info 2>/dev/null || echo "{}")
if echo "$INFO" | grep -q "real_ip"; then
  echo -e "  ${GREEN}[PASS]${NC} X-Real-IP header forwarded correctly"
  ((PASS++))
else
  echo -e "  ${YELLOW}[WARN]${NC} Could not verify X-Real-IP from response"
fi

# --- Summary ---
echo ""
echo -e "${CYAN}━━━ Test Summary ━━━${NC}"
TOTAL=$((PASS + FAIL))
echo -e "  Tests run:    $TOTAL"
echo -e "  ${GREEN}Passed:${NC}       $PASS"
echo -e "  ${RED}Failed:${NC}       $FAIL"

if [[ $FAIL -eq 0 ]]; then
  echo -e "\n  ${GREEN}All tests passed! ✓${NC}\n"
  exit 0
else
  echo -e "\n  ${RED}Some tests failed — check the output above.${NC}\n"
  exit 1
fi
