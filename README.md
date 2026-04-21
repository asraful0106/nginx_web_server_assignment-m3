# 🔒 Nginx Secure Server — HTTPS + SSL + Reverse Proxy

> **Production-like Nginx setup** featuring static hosting, self-signed TLS/SSL, HTTP → HTTPS auto-redirect, and reverse proxy to a Node.js backend.

---

## 📁 Project Structure

```
nginx-ssl-project/
├── web/
│   └── index.html              # Static site ("Secure Server Running via Nginx")
├── nginx/
│   └── secure-app.conf         # Complete Nginx virtual host config
├── backend/
│   └── server.js               # Node.js backend (port 3000)
├── scripts/
│   ├── setup.sh                # Automated full setup script
│   ├── test.sh                 # Verification / test script
│   └── cleanup.sh              # Teardown script
└── README.md
```

---

## ⚙️ Prerequisites

| Requirement | Version |
|-------------|---------|
| OS          | Ubuntu 20.04 / 22.04 / 24.04 LTS |
| Nginx       | 1.18+   |
| OpenSSL     | 1.1+    |
| Node.js     | 18+ (auto-installed by setup.sh if missing) |
| Access      | Root / sudo |

---

## 🚀 Quick Start (Automated)

```bash
# Clone the repository
git clone https://github.com/YOUR_USERNAME/nginx-ssl-project.git
cd nginx-ssl-project

# Run the full setup (as root)
sudo bash scripts/setup.sh

# Verify everything works
sudo bash scripts/test.sh
```

---

## 🔹 Part 1 — Basic Setup (Manual Steps)

### Install Nginx & OpenSSL

```bash
sudo apt-get update
sudo apt-get install -y nginx openssl
nginx -v          # verify nginx
openssl version   # verify openssl
```

### Create Web Root & Deploy HTML

```bash
sudo mkdir -p /var/www/secure-app
sudo cp web/index.html /var/www/secure-app/index.html
sudo chown -R www-data:www-data /var/www/secure-app
sudo chmod -R 755 /var/www/secure-app
```

The `index.html` page displays:
> **"Secure Server Running via Nginx"**

---

## 🔹 Part 2 — SSL Certificate Generation

```bash
# Create SSL directory
sudo mkdir -p /etc/nginx/ssl

# Generate self-signed certificate (365 days, RSA 2048-bit)
sudo openssl req -x509 \
  -nodes \
  -days 365 \
  -newkey rsa:2048 \
  -keyout /etc/nginx/ssl/selfsigned.key \
  -out    /etc/nginx/ssl/selfsigned.crt \
  -subj "/C=BD/ST=Rajshahi/L=Rajshahi/O=SecureApp/OU=DevOps/CN=localhost"
```

**Files stored in:**
```
/etc/nginx/ssl/selfsigned.crt   ← Public certificate
/etc/nginx/ssl/selfsigned.key   ← Private key (chmod 600)
```

**Verify the certificate:**
```bash
openssl x509 -in /etc/nginx/ssl/selfsigned.crt -noout -text | grep -E "Subject:|Not After"
```

---

## 🔹 Part 3 — Nginx Configuration

### Deploy the Config

```bash
sudo cp nginx/secure-app.conf /etc/nginx/sites-available/secure-app

# Disable default site
sudo rm -f /etc/nginx/sites-enabled/default

# Enable secure-app
sudo ln -s /etc/nginx/sites-available/secure-app /etc/nginx/sites-enabled/secure-app
```

### Full Nginx Config (`nginx/secure-app.conf`)

```nginx
# ---- HTTP → HTTPS Redirect (Port 80) ----
server {
    listen 80;
    listen [::]:80;
    server_name _;

    return 301 https://$host$request_uri;
}

# ---- HTTPS Server (Port 443) ----
server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name _;

    ssl_certificate     /etc/nginx/ssl/selfsigned.crt;
    ssl_certificate_key /etc/nginx/ssl/selfsigned.key;

    ssl_protocols             TLSv1.2 TLSv1.3;
    ssl_prefer_server_ciphers on;
    ssl_ciphers               HIGH:!aNULL:!MD5;

    add_header Strict-Transport-Security "max-age=31536000" always;
    add_header X-Frame-Options DENY always;
    add_header X-Content-Type-Options nosniff always;

    root  /var/www/secure-app;
    index index.html;

    location / {
        try_files $uri $uri/ =404;
    }

    location /api/ {
        proxy_pass         http://127.0.0.1:3000/;
        proxy_http_version 1.1;
        proxy_set_header   Host              $host;
        proxy_set_header   X-Real-IP         $remote_addr;
        proxy_set_header   X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_set_header   X-Forwarded-Proto $scheme;
    }

    access_log /var/log/nginx/secure-app.access.log;
    error_log  /var/log/nginx/secure-app.error.log;
}
```

---

## 🔹 Part 4 — Reverse Proxy + Backend

### Start the Node.js Backend

```bash
# Run backend directly
node backend/server.js

# OR run in background (production style)
nohup node backend/server.js > /var/log/backend.log 2>&1 &
```

### Backend Endpoints

| Endpoint | Description |
|----------|-------------|
| `GET http://127.0.0.1:3000/health` | Health check |
| `GET http://127.0.0.1:3000/info`   | Server + proxy info |

### Via Nginx (Reverse Proxy)

| URL | Proxied To |
|-----|-----------|
| `https://localhost/api/health` | `http://127.0.0.1:3000/health` |
| `https://localhost/api/info`   | `http://127.0.0.1:3000/info`   |

**Headers forwarded by Nginx:**
- `Host` — original request host
- `X-Real-IP` — client's real IP
- `X-Forwarded-For` — proxy chain
- `X-Forwarded-Proto` — original protocol (https)

---

## 🔹 Part 5 — Testing

### Config Test & Reload

```bash
# Test Nginx config syntax
sudo nginx -t

# Reload Nginx (zero-downtime)
sudo systemctl reload nginx

# OR full restart
sudo systemctl restart nginx
```

Expected output of `nginx -t`:
```
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

### Test HTTP → HTTPS Redirect

```bash
curl -v http://server-address/
# Look for: HTTP/1.1 301 Moved Permanently
```

### Test HTTPS Static Site

```bash
curl -sk https://server-address
#
# Returns the HTML page content

curl -sk -o /dev/null -w "%{http_code}" https://server-address/
# Returns: 200
```

### Test Backend via Reverse Proxy

```bash
# Health check
curl -sk https://server-address/api/health | python3 -m json.tool

# Info (shows forwarded headers)
curl -sk https://server-address/api/info | python3 -m json.tool
```

**Expected `/api/health` response:**
```json
{
  "status": "healthy",
  "timestamp": "2025-...",
  "uptime": "12.34s"
}
```

**Expected `/api/info` response:**
```json
{
  "message": "Backend running on port 3000",
  "proxied_by": "Nginx (reverse proxy)",
  "host": "3.107.51.240",
  "real_ip": "3.107.51.240",
  "forwarded": "3.107.51.240"
}
```

### Run Automated Tests

```bash
sudo bash scripts/test.sh
```

Expected output:
```
━━━ Running Nginx SSL Setup Tests ━━━

[ Part 5 ] nginx -t config test
  [PASS] nginx -t passed
[ Part 1 ] Nginx service status
  [PASS] Nginx is active (active)
[ Part 2 ] SSL certificate files
  [PASS] /etc/nginx/ssl/selfsigned.crt exists
  [PASS] /etc/nginx/ssl/selfsigned.key exists
...
  All tests passed! ✓
```

---

## 🖼️ Screenshots

HTTPS site in browser | `screenshots/https-browser.png`
![Screenshot](screenshots/https-browser.png)

Self signed SSL (OpenSSL) | `screenshots/self-signed.png`
![Screenshot](screenshots/self-signed.png)

HTTP → HTTPS redirect (curl) | `screenshots/http-redirect.png`
![Screenshot](screenshots/http-redirect.png)

Backend response via proxy | `screenshots/backend-proxy.png`
![Screenshot](screenshots/backend-proxy.png)

`nginx -t` output | `screenshots/nginx-t.png`
![Screenshot](screenshots/nginx-t.png)

---

## 🔧 Useful Commands

```bash
# Check Nginx status
sudo systemctl status nginx

# View access logs
sudo tail -f /var/log/nginx/secure-app.access.log

# View error logs
sudo tail -f /var/log/nginx/secure-app.error.log

# View backend logs
tail -f /var/log/secure-app-backend.log

# Check what's listening on port 80/443/3000
sudo ss -tlnp | grep -E '80|443|3000'

# Check SSL cert expiry
openssl x509 -in /etc/nginx/ssl/selfsigned.crt -noout -enddate

# Test SSL handshake
openssl s_client -connect localhost:443 -brief

# Cleanup / remove everything
sudo bash scripts/cleanup.sh
```

---

## 🏗️ Architecture Diagram

```
Browser / curl
     │
     ├── HTTP :80  ──────────────────────────┐
     │                                        │  301 Redirect
     └── HTTPS :443 ◄───────────────────────┘
              │
              │   /          → /var/www/secure-app/index.html
              │
              │   /api/*     → Nginx Reverse Proxy
              │                      │
              └──────────────────────▼
                              Node.js Backend
                              127.0.0.1:3000
```

---

## 🧹 Cleanup

```bash
sudo bash scripts/cleanup.sh
```