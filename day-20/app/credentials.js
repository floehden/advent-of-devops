// Where the database credentials come from, read at the moment they're needed.
//
//   files (default): one file per key in CREDENTIALS_DIR, from a Kubernetes Secret volume. The
//                    kubelet updates the files when the Secret changes, so a rotation arrives
//                    without a restart.
//   env:             DB_HOST, DB_USERNAME, ... as on the page. Fixed when the process starts: a
//                    rotation only arrives with a new pod.
const fs = require('node:fs');
const path = require('node:path');

const KEYS = ['host', 'port', 'dbname', 'username', 'password'];
const ENV = { host: 'DB_HOST', port: 'DB_PORT', dbname: 'DB_NAME', username: 'DB_USERNAME', password: 'DB_PASSWORD' };

function fromFiles(dir) {
  const c = {};
  for (const k of KEYS) {
    try {
      c[k] = fs.readFileSync(path.join(dir, k), 'utf8').trim();
    } catch (e) {
      if (e.code === 'ENOENT' && k === 'port') continue;
      throw new Error(e.code === 'ENOENT' ? `credential "${k}" missing in ${dir}`
        : `credential "${k}" in ${dir} not readable: ${e.code}`);
    }
  }
  return c;
}

function fromEnv(env) {
  const c = {};
  for (const k of KEYS) {
    if (env[ENV[k]]) c[k] = env[ENV[k]];
    else if (k !== 'port') throw new Error(`missing environment variable ${ENV[k]}`);
  }
  return c;
}

function load({ source = 'files', dir = '/etc/secrets/db', env = process.env } = {}) {
  const c = source === 'env' ? fromEnv(env) : fromFiles(dir);
  return { ...c, port: Number(c.port || 5432) };
}

// Identifies a set of credentials without carrying the password around in logs or maps.
function fingerprint(c) {
  return require('node:crypto').createHash('sha256')
    .update(KEYS.map((k) => `${k}=${c[k]}`).join('\n')).digest('hex').slice(0, 12);
}

module.exports = { load, fingerprint, KEYS };
