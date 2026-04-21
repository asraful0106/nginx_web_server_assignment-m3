#!/usr/bin/env bash
# =============================================================
#  setup.sh — Full Nginx + SSL + Reverse Proxy Setup
#  Run as root: sudo bash setup.sh
# =============================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'

log()  { echo -e "${GREEN}[✔]${NC} $*"; }
info() { echo -e "${BLUE}[i]${NC} $*"; }
warn() { echo -e "${YELLOW}[!]${NC} $*"; }
err()  { echo -e "${RED}[✖]${NC} $*"; exit 1; }
step() { echo -e "\n${CYAN}━━━ $* ━━━${NC}"; }

# ---------- 0. Root check ----------
[[ $EUID -ne 0 ]] && err "Run this script as root: sudo bash setup.sh"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# =============================================================
step "PART 1 — Install Nginx & OpenSSL"
# =============================================================
info "Updating package lists..."
apt-get update -qq

info "Installing nginx and openssl..."
apt-get install -y -qq nginx openssl curl

log "Nginx installed: $(nginx -v 2>&1)"
log "OpenSSL installed: $(openssl version)"

# =============================================================
step "PART 1 — Create Web Root & HTML Page"
# =============================================================
WEB_ROOT="/var/www/secure-app"
mkdir -p "$WEB_ROOT"
cp "$SCRIPT_DIR/web/index.html" "$WEB_ROOT/index.html"
chown -R www-data:www-data "$WEB_ROOT"
chmod -R 755 "$WEB_ROOT"
log "Web root created at $WEB_ROOT"
log "HTML page deployed"

# =============================================================
step "PART 2 — Generate Self-Signed SSL Certificate (365 days)"
# =============================================================
SSL_DIR="/etc/nginx/ssl"
mkdir -p "$SSL_DIR"

info "Generating self-signed SSL certificate..."
openssl req -x509 \
  -nodes \
  -days 365 \
  -newkey rsa:2048 \
  -keyout "$SSL_DIR/selfsigned.key" \
  -out    "$SSL_DIR/selfsigned.crt" \
  -subj "/C=BD/ST=Rajshahi/L=Rajshahi/O=SecureApp/OU=DevOps/CN=localhost" \
  2>/dev/null

chmod 600 "$SSL_DIR/selfsigned.key"
chmod 644 "$SSL_DIR/selfsigned.crt"

log "Certificate: $SSL_DIR/selfsigned.crt"
log "Private Key: $SSL_DIR/selfsigned.key"
log "Validity: $(openssl x509 -in $SSL_DIR/selfsigned.crt -noout -dates 2>/dev/null | tr '\n' ' ')"

# =============================================================
step "PART 3 — Configure Nginx (HTTP redirect + HTTPS + SSL)"
# =============================================================
CONF_SRC="$SCRIPT_DIR/nginx/secure-app.conf"
CONF_DEST="/etc/nginx/sites-available/secure-app"
CONF_LINK="/etc/nginx/sites-enabled/secure-app"

info "Deploying Nginx config..."
cp "$CONF_SRC" "$CONF_DEST"

# Disable default site to avoid port conflicts
if [[ -L /etc/nginx/sites-enabled/default ]]; then
  rm -f /etc/nginx/sites-enabled/default
  warn "Default Nginx site disabled"
fi

# Enable secure-app site
ln -sf "$CONF_DEST" "$CONF_LINK"
log "Config installed: $CONF_DEST"
log "Symlink created:  $CONF_LINK"

# =============================================================
step "PART 4 — Start Backend Server (port 3000)"
# =============================================================
# Check Node.js
if ! command -v node &>/dev/null; then
  info "Node.js not found — installing..."
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash - &>/dev/null
  apt-get install -y -qq nodejs
fi
log "Node.js: $(node -v)"

# Kill any existing server on port 3000
pkill -f "backend/server.js" 2>/dev/null || true

# Copy backend to a stable location
mkdir -p /opt/secure-app-backend
cp "$SCRIPT_DIR/backend/server.js" /opt/secure-app-backend/server.js

# Start backend in background using nohup
nohup node /opt/secure-app-backend/server.js \
  > /var/log/secure-app-backend.log 2>&1 &

BACKEND_PID=$!
sleep 1

if kill -0 "$BACKEND_PID" 2>/dev/null; then
  log "Backend started (PID $BACKEND_PID) on port 3000"
else
  err "Backend failed to start — check /var/log/secure-app-backend.log"
fi

# =============================================================
step "PART 5 — Test & Reload Nginx"
# =============================================================
info "Running nginx -t (config test)..."
nginx -t && log "Nginx config syntax OK"

info "Reloading Nginx..."
systemctl reload nginx || systemctl restart nginx
log "Nginx reloaded successfully"

# =============================================================
step "Verification"
# =============================================================
sleep 1

info "Testing HTTP → HTTPS redirect..."
REDIRECT=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 http://localhost/ 2>/dev/null || echo "000")
if [[ "$REDIRECT" == "301" ]]; then
  log "HTTP redirect working (301 Moved Permanently)"
else
  warn "HTTP redirect returned: $REDIRECT (may need domain/hosts adjustment)"
fi

info "Testing HTTPS static site..."
HTTPS_CODE=$(curl -sk -o /dev/null -w "%{http_code}" --max-time 5 https://localhost/ 2>/dev/null || echo "000")
if [[ "$HTTPS_CODE" == "200" ]]; then
  log "HTTPS static site working (200 OK)"
else
  warn "HTTPS returned: $HTTPS_CODE"
fi

info "Testing backend via reverse proxy..."
API_CODE=$(curl -sk -o /dev/null -w "%{http_code}" --max-time 5 https://localhost/api/health 2>/dev/null || echo "000")
if [[ "$API_CODE" == "200" ]]; then
  log "Reverse proxy to backend working (200 OK)"
else
  warn "Backend proxy returned: $API_CODE"
fi

# =============================================================
echo ""
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}  Setup Complete!${NC}"
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""
echo -e "  ${CYAN}Static Site (HTTPS):${NC}  https://localhost/"
echo -e "  ${CYAN}HTTP Redirect:${NC}        http://localhost/  →  https://localhost/"
echo -e "  ${CYAN}Backend Health:${NC}       https://localhost/api/health"
echo -e "  ${CYAN}Backend Info:${NC}         https://localhost/api/info"
echo ""
echo -e "  ${YELLOW}Note:${NC} Use -k flag with curl for self-signed cert"
echo -e "  ${YELLOW}Note:${NC} Accept security warning in browser"
echo ""
