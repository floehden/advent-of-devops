import express from 'express';
import { readFileSync } from 'node:fs';

const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));

export function createApp() {
  const app = express();
  app.disable('x-powered-by');

  // Liveness: the process answers. Add readiness checks (database, queues) as /ready.
  app.get('/health', (_req, res) => {
    res.json({ status: 'ok' });
  });

  app.get('/', (_req, res) => {
    res.json({ name: pkg.name, version: pkg.version });
  });

  app.use((_req, res) => {
    res.status(404).json({ error: 'not found' });
  });

  app.use(errorHandler);

  return app;
}

// Express 5 passes rejected promises from async handlers here too. No details to the client.
export function errorHandler(err, _req, res, _next) {
  console.error(err);
  res.status(500).json({ error: 'internal error' });
}
