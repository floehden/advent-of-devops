'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');
const { createServer, loadToken, MIN_TOKEN_LENGTH } = require('../src/server.js');

const TOKEN = 'x'.repeat(MIN_TOKEN_LENGTH);

async function withServer(fn) {
  const server = createServer(TOKEN);
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
  const base = `http://127.0.0.1:${server.address().port}`;
  try {
    await fn(base);
  } finally {
    server.close();
  }
}

test('public endpoints answer', () =>
  withServer(async (base) => {
    for (const p of ['/health', '/ready', '/api/hello']) {
      assert.equal((await fetch(base + p)).status, 200, p);
    }
    assert.equal((await fetch(`${base}/nope`)).status, 404);
  }));

test('admin needs the exact token', () =>
  withServer(async (base) => {
    const get = (auth) => fetch(`${base}/api/admin`, { headers: auth ? { Authorization: auth } : {} });
    assert.equal((await get()).status, 401);
    assert.equal((await get('Bearer wrong')).status, 401);
    assert.equal((await get(`Bearer ${TOKEN}x`)).status, 401);
    assert.equal((await get(TOKEN)).status, 401);
    assert.equal((await get(`Bearer ${TOKEN}`)).status, 200);
  }));

test('only GET and HEAD', () =>
  withServer(async (base) => {
    const res = await fetch(`${base}/api/hello`, { method: 'POST', body: 'x' });
    assert.equal(res.status, 405);
  }));

test('no default token: a missing or short token file is refused', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'token-'));
  assert.throws(() => loadToken(path.join(dir, 'missing')), /cannot read/);
  fs.writeFileSync(path.join(dir, 'short'), 'password123\n');
  assert.throws(() => loadToken(path.join(dir, 'short')), /at least/);
  fs.writeFileSync(path.join(dir, 'ok'), `${TOKEN}\n`);
  assert.equal(loadToken(path.join(dir, 'ok')), TOKEN);
});
