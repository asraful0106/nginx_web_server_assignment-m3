/**
 * backend/server.js
 * Simple Express backend — runs on port 3000
 * Nginx reverse-proxies /api/* → this server
 */

const http = require("http");
const os   = require("os");

const PORT = 3000;

// ---- tiny JSON response helper ----
function json(res, statusCode, payload) {
  const body = JSON.stringify(payload, null, 2);
  res.writeHead(statusCode, {
    "Content-Type":  "application/json",
    "X-Powered-By":  "Node.js Backend (port 3000)",
  });
  res.end(body);
}

// ---- request router ----
const server = http.createServer((req, res) => {
  const url = req.url.replace(/\/$/, "") || "/";

  console.log(`[${new Date().toISOString()}] ${req.method} ${url}`);

  // GET /health
  if (url === "/health" && req.method === "GET") {
    return json(res, 200, {
      status:    "healthy",
      timestamp: new Date().toISOString(),
      uptime:    process.uptime().toFixed(2) + "s",
    });
  }

  // GET /info
  if (url === "/info" && req.method === "GET") {
    return json(res, 200, {
      message:    "Backend running on port 3000",
      proxied_by: "Nginx (reverse proxy)",
      host:       req.headers["host"]          || "unknown",
      real_ip:    req.headers["x-real-ip"]     || req.socket.remoteAddress,
      forwarded:  req.headers["x-forwarded-for"] || "direct",
      node:       process.version,
      platform:   os.platform(),
      hostname:   os.hostname(),
    });
  }

  // 404 fallback
  return json(res, 404, {
    error: "Route not found",
    routes: ["/health", "/info"],
  });
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(`✅  Backend listening on http://127.0.0.1:${PORT}`);
  // console.log(`    Via Nginx: https://<domain>/api/health`);
  // console.log(`    Via Nginx: https://<domain>/api/info`);
});

server.on("error", (err) => {
  console.error("Server error:", err.message);
  process.exit(1);
});
