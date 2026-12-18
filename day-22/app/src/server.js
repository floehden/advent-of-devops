import http from 'node:http';
import os from 'node:os';
import { message } from './message.js';

const port = Number(process.env.PORT ?? 8080);
const version = process.env.APP_VERSION ?? 'dev';
const started = new Date().toISOString();

export function handler(req, res) {
  const url = new URL(req.url, 'http://localhost');
  if (url.pathname === '/healthz') {
    res.writeHead(200, { 'content-type': 'text/plain' });
    res.end('ok\n');
    return;
  }
  if (url.pathname !== '/') {
    res.writeHead(404, { 'content-type': 'text/plain' });
    res.end('not found\n');
    return;
  }
  res.writeHead(200, { 'content-type': 'text/plain' });
  res.end(`${message}\nversion: ${version}\npod: ${os.hostname()}\nstarted: ${started}\n`);
}

const server = http.createServer(handler);

if (import.meta.url === `file://${process.argv[1]}`) {
  server.listen(port, () => console.log(`listening on ${port}`));
  // Kubernetes sends SIGTERM on rollout; node --watch sends it on every restart.
  for (const sig of ['SIGTERM', 'SIGINT']) {
    process.on(sig, () => server.close(() => process.exit(0)));
  }
}
