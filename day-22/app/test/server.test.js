import { test } from 'node:test';
import assert from 'node:assert/strict';
import { handler } from '../src/server.js';
import { message } from '../src/message.js';

function call(path) {
  return new Promise((resolve) => {
    const res = {
      status: 0,
      body: '',
      writeHead(s) { this.status = s; },
      end(b) { this.body = b; resolve(this); },
    };
    handler({ url: path }, res);
  });
}

test('/ answers with the message and the version', async () => {
  const r = await call('/');
  assert.equal(r.status, 200);
  assert.match(r.body, new RegExp(`^${message}\n`));
  assert.match(r.body, /version: /);
});

test('/healthz answers ok', async () => {
  const r = await call('/healthz');
  assert.equal(r.status, 200);
  assert.equal(r.body, 'ok\n');
});

test('other paths are 404', async () => {
  assert.equal((await call('/nope')).status, 404);
});
