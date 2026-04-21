#!/usr/bin/env bash
# cleanup.sh — Remove all resources created by setup.sh
set -euo pipefail

echo "Removing Nginx site config..."
rm -f /etc/nginx/sites-enabled/secure-app
rm -f /etc/nginx/sites-available/secure-app

echo "Restoring default Nginx site..."
ln -sf /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default 2>/dev/null || true

echo "Stopping backend..."
pkill -f "secure-app-backend/server.js" 2>/dev/null || true

echo "Removing SSL certs..."
rm -rf /etc/nginx/ssl

echo "Removing web root..."
rm -rf /var/www/secure-app

echo "Removing backend files..."
rm -rf /opt/secure-app-backend

echo "Reloading Nginx..."
nginx -t && systemctl reload nginx

echo "Done. All resources cleaned up."
