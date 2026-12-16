const { test } = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const credentials = require('../credentials');

function dir(files) {
  const d = fs.mkdtempSync(path.join(os.tmpdir(), 'creds-'));
  for (const [k, v] of Object.entries(files)) fs.writeFileSync(path.join(d, k), v);
  return d;
}

const full = { host: 'db', port: '5433', dbname: 'app', username: 'app', password: 'pw1\n' };

test('files: reads each key, trims the newline, port as a number', () => {
  assert.deepStrictEqual(credentials.load({ dir: dir(full) }),
    { host: 'db', port: 5433, dbname: 'app', username: 'app', password: 'pw1' });
});

test('files: a changed file is read on the next call', () => {
  const d = dir(full);
  const before = credentials.fingerprint(credentials.load({ dir: d }));
  fs.writeFileSync(path.join(d, 'password'), 'pw2');
  fs.writeFileSync(path.join(d, 'username'), 'app_clone');
  const c = credentials.load({ dir: d });
  assert.strictEqual(c.username, 'app_clone');
  assert.notStrictEqual(credentials.fingerprint(c), before);
});

test('files: port is optional, everything else is required', () => {
  const { port, ...noPort } = full;
  assert.strictEqual(credentials.load({ dir: dir(noPort) }).port, 5432);
  const { password, ...noPassword } = full;
  assert.throws(() => credentials.load({ dir: dir(noPassword) }), /"password" missing/);
});

test('env: the page\'s variable names', () => {
  const env = { DB_HOST: 'db', DB_NAME: 'app', DB_USERNAME: 'app', DB_PASSWORD: 'pw' };
  assert.strictEqual(credentials.load({ source: 'env', env }).username, 'app');
  delete env.DB_PASSWORD;
  assert.throws(() => credentials.load({ source: 'env', env }), /DB_PASSWORD/);
});

test('fingerprint: no password in it, but changes with the password', () => {
  const c = credentials.load({ dir: dir(full) });
  const fp = credentials.fingerprint(c);
  assert.match(fp, /^[0-9a-f]{12}$/);
  assert.ok(!fp.includes('pw1'));
  assert.notStrictEqual(fp, credentials.fingerprint({ ...c, password: 'other' }));
});

test('files: an unreadable file is reported as such, not as missing', { skip: process.getuid?.() === 0 }, () => {
  const d = dir(full);
  fs.chmodSync(path.join(d, 'password'), 0o000);
  assert.throws(() => credentials.load({ dir: d }), /"password" .* not readable: EACCES/);
});
