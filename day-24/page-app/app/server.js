// Scaffolding: the app the page's hardened Dockerfile builds.
const http = require('node:http');
http.createServer((req, res) => {
  const ok = req.url === '/health' || req.url === '/ready' || req.url === '/';
  res.writeHead(ok ? 200 : 404, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify({ status: ok ? 'ok' : 'not found' }));
}).listen(3000);
