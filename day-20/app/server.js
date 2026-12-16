// Day 20 app: a visit counter in PostgreSQL. No credentials in the code or the image; they're read
// on every request (credentials.js), and a new set gets a new connection pool.
const http = require('node:http');
const { Pool } = require('pg');
const credentials = require('./credentials');

const PORT = Number(process.env.PORT || 3000);
const SOURCE = process.env.CREDENTIALS_SOURCE || 'files';
const DIR = process.env.CREDENTIALS_DIR || '/etc/secrets/db';

let current = null; // { fp, user, pool }

function pool() {
  const c = credentials.load({ source: SOURCE, dir: DIR });
  const fp = credentials.fingerprint(c);
  if (current && current.fp === fp) return current;
  const previous = current;
  current = {
    fp,
    user: c.username,
    pool: new Pool({
      host: c.host, port: c.port, database: c.dbname, user: c.username, password: c.password,
      max: 5, connectionTimeoutMillis: 3000, idleTimeoutMillis: 10000,
      // Connections are renewed every minute. An open connection survives a password change, so
      // without this, a stale password would only show after a restart or a database failover.
      maxLifetimeSeconds: 60,
    }),
  };
  current.pool.on('error', () => {}); // a broken idle connection is replaced on the next query
  // The user name isn't secret; the password never goes into a log.
  console.log(JSON.stringify({ msg: 'credentials loaded', source: SOURCE, user: c.username, fp,
    previous: previous ? previous.user : null }));
  if (previous) previous.pool.end().catch(() => {}); // running queries finish first
  return current;
}

async function visit() {
  const p = pool();
  const r = await p.pool.query(
    'INSERT INTO visits DEFAULT VALUES RETURNING by_user, (SELECT count(*) + 1 FROM visits) AS visits');
  return { user: r.rows[0].by_user, visits: Number(r.rows[0].visits), source: SOURCE };
}

function send(res, status, body) {
  res.writeHead(status, { 'content-type': 'application/json', 'cache-control': 'no-store' });
  res.end(JSON.stringify(body));
}

const server = http.createServer(async (req, res) => {
  try {
    if (req.url === '/healthz') return send(res, 200, { status: 'ok' }); // process only, no DB
    if (req.url === '/') return send(res, 200, await visit());
    send(res, 404, { error: 'not found' });
  } catch (e) {
    // The driver's message (e.g. "password authentication failed for user ...") holds no secret.
    console.error(JSON.stringify({ msg: 'request failed', error: e.message }));
    send(res, 503, { error: e.message });
  }
});

server.listen(PORT, () => console.log(JSON.stringify({ msg: 'listening', port: PORT, source: SOURCE })));
process.on('SIGTERM', () => server.close(() => (current ? current.pool.end() : Promise.resolve()).finally(() => process.exit(0))));
