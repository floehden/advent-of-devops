import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { start } from '../src/server.js';
import { errorHandler } from '../src/app.js';

const run = promisify(execFile);
let server;
let base;

before(async () => {
  server = start({ port: 0, logLevel: 'info', nodeEnv: 'test' });
  await new Promise((resolve) => server.once('listening', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(() => server.close());

test('GET /health', async () => {
  const res = await fetch(`${base}/health`);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { status: 'ok' });
});

test('GET / returns name and version', async () => {
  const body = await (await fetch(`${base}/`)).json();
  assert.equal(typeof body.name, 'string');
  assert.match(body.version, /^\d+\.\d+\.\d+/);
});

test('unknown paths are JSON 404s', async () => {
  const res = await fetch(`${base}/nope`);
  assert.equal(res.status, 404);
  assert.deepEqual(await res.json(), { error: 'not found' });
});

test('no X-Powered-By header', async () => {
  const res = await fetch(`${base}/health`);
  assert.equal(res.headers.get('x-powered-by'), null);
});

test('healthcheck script: 0 when healthy, 1 when not', async () => {
  const env = { ...process.env, PORT: String(server.address().port) };
  await run(process.execPath, ['src/healthcheck.js'], { env });

  await assert.rejects(
    run(process.execPath, ['src/healthcheck.js'], { env: { ...process.env, PORT: '1' } }),
    (err) => err.code === 1,
  );
});

test('errors become a 500 without details', (t) => {
  t.mock.method(console, 'error', () => {});
  const res = {
    status(code) {
      this.code = code;
      return this;
    },
    json(body) {
      this.body = body;
    },
  };
  errorHandler(new Error('secret detail'), {}, res, () => {});
  assert.equal(res.code, 500);
  assert.deepEqual(res.body, { error: 'internal error' });
});
