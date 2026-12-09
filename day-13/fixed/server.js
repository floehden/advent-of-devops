// Same endpoints as the vulnerable app, without lodash: /api/settings copies only known keys,
// so a "__proto__" key in the request body can't change Object.prototype.
const crypto = require('node:crypto');
const fs = require('node:fs');
const express = require('express');

const app = express();
const PORT = Number(process.env.PORT) || 3000;
const SETTINGS = ['theme', 'language'];

// Secrets come from files (a Kubernetes Secret volume, Docker secrets), named by NAME_FILE.
// Not from environment variables: those show up in `docker inspect`, crash reports and every
// child process, and end up in the image if someone sets them with ENV.
function secret(name) {
  const file = process.env[`${name}_FILE`];
  return file ? fs.readFileSync(file, 'utf8').trim() : undefined;
}
const API_KEY = secret('API_KEY');

function validKey(given) {
  if (!API_KEY || typeof given !== 'string') return false;
  const a = Buffer.from(given);
  const b = Buffer.from(API_KEY);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

app.disable('x-powered-by');
app.use(express.json({ limit: '10kb' }));

app.get('/health', (req, res) => res.json({ status: 'healthy' }));

app.get('/', (req, res) => res.send('Hello from the fixed app!'));

app.post('/api/settings', (req, res) => {
  const settings = { theme: 'light' };
  for (const key of SETTINGS) {
    if (typeof req.body?.[key] === 'string') settings[key] = req.body[key];
  }
  res.json(settings);
});

// Needs the API key in the X-API-Key header; without a configured key it's closed.
app.get('/api/admin', (req, res) => {
  if (!validKey(req.get('x-api-key'))) return res.sendStatus(401);
  res.json({ admin: true });
});

const server = app.listen(PORT, () => console.log(`Server running on port ${PORT}`));

// Node as PID 1 ignores SIGTERM unless the app handles it (Days 5 and 8).
process.on('SIGTERM', () => server.close(() => process.exit(0)));
