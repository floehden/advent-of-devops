// The app behind nginx: plain Node.js, no dependencies.
//
//   GET /health        alive
//   GET /ready         ready (the admin token is loaded)
//   GET /api/hello     public
//   GET /api/admin     needs "Authorization: Bearer <token>"
//
// The admin token is read from a file (a Kubernetes Secret mounted read-only). There is no
// default: without the file, or with a short token, the app refuses to start.
'use strict';

const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');

const MIN_TOKEN_LENGTH = 32;

function loadToken(path) {
  let token;
  try {
    token = fs.readFileSync(path, 'utf8').trim();
  } catch (err) {
    throw new Error(`admin token: cannot read ${path} (${err.code})`);
  }
  if (token.length < MIN_TOKEN_LENGTH) {
    throw new Error(`admin token: ${token.length} characters, at least ${MIN_TOKEN_LENGTH} required`);
  }
  return token;
}

// Compare digests, so neither the length nor the content leaks through timing.
function tokenMatches(given, expected) {
  const a = crypto.createHash('sha256').update(given).digest();
  const b = crypto.createHash('sha256').update(expected).digest();
  return crypto.timingSafeEqual(a, b);
}

function createServer(token) {
  return http.createServer((req, res) => {
    const send = (code, body, headers = {}) => {
      const data = JSON.stringify(body);
      res.writeHead(code, {
        'Content-Type': 'application/json; charset=utf-8',
        'Content-Length': Buffer.byteLength(data),
        'Cache-Control': 'no-store',
        ...headers,
      });
      res.end(data);
    };

    if (req.method !== 'GET' && req.method !== 'HEAD') {
      return send(405, { error: 'method not allowed' }, { Allow: 'GET, HEAD' });
    }
    const path = req.url.split('?')[0];
    switch (path) {
      case '/health':
        return send(200, { status: 'ok' });
      case '/ready':
        return send(200, { status: 'ready' });
      case '/api/hello':
        return send(200, { message: 'hello from a hardened container' });
      case '/api/admin': {
        const auth = req.headers.authorization || '';
        const given = auth.startsWith('Bearer ') ? auth.slice(7) : '';
        if (!given || !tokenMatches(given, token)) {
          return send(401, { error: 'unauthorized' }, { 'WWW-Authenticate': 'Bearer' });
        }
        return send(200, { admin: true });
      }
      default:
        return send(404, { error: 'not found' });
    }
  });
}

if (require.main === module) {
  const tokenFile = process.env.ADMIN_TOKEN_FILE || '/run/secrets/app/admin-token';
  let token;
  try {
    token = loadToken(tokenFile);
  } catch (err) {
    console.error(err.message);
    process.exit(1);
  }
  const port = Number(process.env.PORT || 3000);
  const server = createServer(token);
  server.headersTimeout = 10_000;
  server.requestTimeout = 10_000;
  server.listen(port, () => console.log(`listening on ${port}`));
  process.on('SIGTERM', () => server.close(() => process.exit(0)));
}

module.exports = { createServer, loadToken, tokenMatches, MIN_TOKEN_LENGTH };
