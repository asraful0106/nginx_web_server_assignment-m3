#!/usr/bin/env bash
# =============================================================
#  setup.sh — Full Nginx + SSL + Reverse Proxy Setup
#  Run as root: sudo bash setup.sh [IP_OR_DOMAIN]
#
#  Optional argument: pass your own IP or domain name
#    sudo bash setup.sh 54.123.45.67
#    sudo bash setup.sh myserver.example.com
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

# Resolve project root (one level up from scripts/)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# =============================================================
step "Detecting Server IP / Domain"
# =============================================================

# Allow manual override: sudo bash setup.sh 1.2.3.4
if [[ $# -ge 1 && -n "${1:-}" ]]; then
  SERVER_HOST="$1"
  log "Using user-provided host: $SERVER_HOST"
else
  info "Auto-detecting public IP..."
  SERVER_HOST=""

  # 1. AWS EC2 IMDSv2
  TOKEN=$(curl -sf --max-time 2 \
    -X PUT "http://169.254.169.254/latest/api/token" \
    -H "X-aws-ec2-metadata-token-ttl-seconds: 21600" 2>/dev/null || true)
  if [[ -n "$TOKEN" ]]; then
    SERVER_HOST=$(curl -sf --max-time 2 \
      -H "X-aws-ec2-metadata-token: $TOKEN" \
      http://169.254.169.254/latest/meta-data/public-ipv4 2>/dev/null || true)
  fi

  # 2. AWS IMDSv1 fallback
  if [[ -z "$SERVER_HOST" ]]; then
    SERVER_HOST=$(curl -sf --max-time 2 \
      http://169.254.169.254/latest/meta-data/public-ipv4 2>/dev/null || true)
  fi

  # 3. General public IP lookup
  if [[ -z "$SERVER_HOST" ]]; then
    SERVER_HOST=$(curl -sf --max-time 5 https://api.ipify.org 2>/dev/null || true)
  fi

  # 4. Fallback: private/internal IP
  if [[ -z "$SERVER_HOST" ]]; then
    SERVER_HOST=$(hostname -I | awk '{print $1}')
    warn "Could not detect public IP — using private IP: $SERVER_HOST"
  fi

  log "Detected server IP: $SERVER_HOST"
fi

# Determine SAN type: IP address vs domain name
if [[ "$SERVER_HOST" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  SAN_TYPE="IP"
else
  SAN_TYPE="DNS"
fi
log "SAN type: $SAN_TYPE:$SERVER_HOST"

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

# Write OpenSSL config with SAN extension
# SAN is REQUIRED by Chrome, Firefox, and modern curl — CN alone is rejected
SSL_CNF="$SSL_DIR/openssl-san.cnf"
cat > "$SSL_CNF" <<EOF
[req]
default_bits       = 2048
prompt             = no
default_md         = sha256
distinguished_name = dn
x509_extensions    = v3_req

[dn]
C  = BD
ST = Rajshahi
L  = Rajshahi
O  = SecureApp
OU = DevOps
CN = ${SERVER_HOST}

[v3_req]
subjectAltName   = ${SAN_TYPE}:${SERVER_HOST}
keyUsage         = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
EOF

info "Generating self-signed SSL certificate for: $SERVER_HOST"
openssl req -x509 \
  -nodes \
  -days 365 \
  -newkey rsa:2048 \
  -keyout "$SSL_DIR/selfsigned.key" \
  -out    "$SSL_DIR/selfsigned.crt" \
  -config "$SSL_CNF" \
  2>/dev/null

chmod 600 "$SSL_DIR/selfsigned.key"
chmod 644 "$SSL_DIR/selfsigned.crt"

log "Certificate : $SSL_DIR/selfsigned.crt"
log "Private Key : $SSL_DIR/selfsigned.key"
log "CN / SAN    : $SERVER_HOST"
log "Validity    : $(openssl x509 -in $SSL_DIR/selfsigned.crt -noout -dates 2>/dev/null | tr '\n' '  ')"

SAN_CHECK=$(openssl x509 -in "$SSL_DIR/selfsigned.crt" -noout -ext subjectAltName 2>/dev/null || true)
log "SAN field   : $SAN_CHECK"

# =============================================================
step "PART 3 — Configure Nginx (HTTP redirect + HTTPS + SSL)"
# =============================================================
CONF_DEST="/etc/nginx/sites-available/secure-app"
CONF_LINK="/etc/nginx/sites-enabled/secure-app"

info "Writing Nginx config for server_name: $SERVER_HOST ..."

cat > "$CONF_DEST" <<NGINXCONF
# ============================================================
#  Nginx Configuration — secure-app
#  Auto-generated by setup.sh for: ${SERVER_HOST}
# ============================================================

# --------------- HTTP → HTTPS Redirect (Port 80) -----------
server {
    listen 80;
    listen [::]:80;
    server_name ${SERVER_HOST};

    return 301 https://\$host\$request_uri;
}

# --------------- HTTPS Server (Port 443) -------------------
server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name ${SERVER_HOST};

    ssl_certificate     /etc/nginx/ssl/selfsigned.crt;
    ssl_certificate_key /etc/nginx/ssl/selfsigned.key;

    ssl_protocols             TLSv1.2 TLSv1.3;
    ssl_prefer_server_ciphers on;
    ssl_ciphers               HIGH:!aNULL:!MD5;
    ssl_session_cache         shared:SSL:10m;
    ssl_session_timeout       10m;

    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
    add_header X-Frame-Options           DENY                                  always;
    add_header X-Content-Type-Options    nosniff                               always;
    add_header X-XSS-Protection          "1; mode=block"                       always;

    root  /var/www/secure-app;
    index index.html;

    location / {
        try_files \$uri \$uri/ =404;
    }

    location /api/ {
        proxy_pass         http://127.0.0.1:3000/;
        proxy_http_version 1.1;
        proxy_set_header   Host              \$host;
        proxy_set_header   X-Real-IP         \$remote_addr;
        proxy_set_header   X-Forwarded-For   \$proxy_add_x_forwarded_for;
        proxy_set_header   X-Forwarded-Proto \$scheme;
        proxy_set_header   Upgrade           \$http_upgrade;
        proxy_set_header   Connection        "upgrade";
        proxy_connect_timeout 60s;
        proxy_send_timeout    60s;
        proxy_read_timeout    60s;
    }

    access_log /var/log/nginx/secure-app.access.log;
    error_log  /var/log/nginx/secure-app.error.log;
}
NGINXCONF

if [[ -L /etc/nginx/sites-enabled/default ]]; then
  rm -f /etc/nginx/sites-enabled/default
  warn "Default Nginx site disabled"
fi

ln -sf "$CONF_DEST" "$CONF_LINK"
log "Config installed : $CONF_DEST"
log "Symlink created  : $CONF_LINK"
log "server_name set  : $SERVER_HOST"

# =============================================================
step "PART 4 — Start Backend Server (port 3000)"
# =============================================================
if ! command -v node &>/dev/null; then
  info "Node.js not found — installing from Ubuntu repos..."
  apt-get install -y -qq nodejs
fi
log "Node.js: $(node -v)"

pkill -f "secure-app-backend/server.js" 2>/dev/null || true

mkdir -p /opt/secure-app-backend
cp "$SCRIPT_DIR/backend/server.js" /opt/secure-app-backend/server.js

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
REDIRECT=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 \
  "http://${SERVER_HOST}/" 2>/dev/null || echo "000")
if [[ "$REDIRECT" == "301" ]]; then
  log "HTTP redirect working (301 Moved Permanently)"
else
  warn "HTTP redirect returned: $REDIRECT"
fi

info "Testing HTTPS static site..."
HTTPS_CODE=$(curl -sk -o /dev/null -w "%{http_code}" --max-time 5 \
  "https://${SERVER_HOST}/" 2>/dev/null || echo "000")
if [[ "$HTTPS_CODE" == "200" ]]; then
  log "HTTPS static site working (200 OK)"
else
  warn "HTTPS returned: $HTTPS_CODE"
fi

info "Testing backend via reverse proxy..."
API_CODE=$(curl -sk -o /dev/null -w "%{http_code}" --max-time 5 \
  "https://${SERVER_HOST}/api/health" 2>/dev/null || echo "000")
if [[ "$API_CODE" == "200" ]]; then
  log "Reverse proxy to backend working (200 OK)"
else
  warn "Backend proxy returned: $API_CODE"
fi

# =============================================================
echo ""
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}  Setup Complete!${NC}"
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""
echo -e "  ${CYAN}Server Host:${NC}          ${SERVER_HOST}"
echo -e "  ${CYAN}Static Site (HTTPS):${NC}  https://${SERVER_HOST}/"
echo -e "  ${CYAN}HTTP Redirect:${NC}        http://${SERVER_HOST}/  →  https://${SERVER_HOST}/"
echo -e "  ${CYAN}Backend Health:${NC}       https://${SERVER_HOST}/api/health"
echo -e "  ${CYAN}Backend Info:${NC}         https://${SERVER_HOST}/api/info"
echo ""
echo -e "  ${YELLOW}Cert CN/SAN:${NC}          ${SAN_TYPE}:${SERVER_HOST}"
echo -e "  ${YELLOW}Note:${NC} Use -k with curl (self-signed cert)"
echo -e "  ${YELLOW}Note:${NC} In browser: accept the security warning once"
echo -e "        OR import /etc/nginx/ssl/selfsigned.crt into your OS/browser trust store"
echo ""