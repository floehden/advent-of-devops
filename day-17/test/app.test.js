'use strict';
// Unit tests for src/app.js with an in-memory table: node --test 'test/*.test.js'
const test = require('node:test');
const assert = require('node:assert/strict');
const { createHandlers } = require('../src/app');

const ID = '0b6c8a2e-4f1d-4c3b-9a7e-2d5f6e8a9b10';
const NOW = new Date('2026-12-17T08:00:00.000Z');

function setup(overrides = {}) {
  const rows = new Map();
  const lines = [];
  const db = {
    async get(id) { return rows.get(id) ?? null; },
    async put(item) {
      if (rows.has(item.id)) throw Object.assign(new Error('exists'), { name: 'ConditionalCheckFailedException' });
      rows.set(item.id, item);
    },
    async list(limit, startKey) {
      const all = [...rows.values()].sort((a, b) => a.id.localeCompare(b.id));
      const from = startKey ? all.findIndex((r) => r.id === startKey.id) + 1 : 0;
      const items = all.slice(from, from + limit);
      return { items, lastKey: from + limit < all.length ? { id: items.at(-1).id } : undefined };
    },
  };
  const logger = { log: (l) => lines.push(JSON.parse(l)), error: (l) => lines.push(JSON.parse(l)) };
  let n = 0;
  const h = createHandlers({
    db, stage: 'test', now: () => NOW, logger,
    newId: () => `${ID.slice(0, -2)}${String(n++).padStart(2, '0')}`,
    ...overrides,
  });
  return { h, rows, lines, db };
}
const ev = (e = {}) => ({ requestContext: { requestId: 'req-1' }, ...e });
const body = (res) => JSON.parse(res.body);

test('hello: default name, stage, requestId, CORS and JSON headers', async () => {
  const res = await setup().h.hello(ev());
  assert.equal(res.statusCode, 200);
  assert.deepEqual(body(res), { message: 'Hello, World!', timestamp: NOW.toISOString(), requestId: 'req-1', stage: 'test' });
  assert.equal(res.headers['Content-Type'], 'application/json');
  assert.equal(res.headers['Access-Control-Allow-Origin'], '*');
});

test('hello: name from the query string, trimmed; blank falls back to World', async () => {
  const { h } = setup();
  assert.equal(body(await h.hello(ev({ queryStringParameters: { name: ' DevOps ' } }))).message, 'Hello, DevOps!');
  assert.equal(body(await h.hello(ev({ queryStringParameters: { name: '   ' } }))).message, 'Hello, World!');
});

test('hello: a name over 100 characters is a 400', async () => {
  const res = await setup().h.hello(ev({ queryStringParameters: { name: 'x'.repeat(101) } }));
  assert.equal(res.statusCode, 400);
});

test('hello: works without requestContext (direct invoke) using the Lambda request id', async () => {
  const res = await setup().h.hello({}, { awsRequestId: 'lambda-1' });
  assert.equal(body(res).requestId, 'lambda-1');
});

test('allowed origin is configurable', async () => {
  const res = await setup({ allowedOrigin: 'https://example.org' }).h.hello(ev());
  assert.equal(res.headers['Access-Control-Allow-Origin'], 'https://example.org');
});

test('createUser: 201, Location, normalized fields, stored in the table', async () => {
  const { h, rows } = setup();
  const res = await h.createUser(ev({ body: JSON.stringify({ name: ' Ada ', email: ' Ada@Example.ORG ' }) }));
  assert.equal(res.statusCode, 201);
  const u = body(res);
  assert.equal(res.headers.Location, `/users/${u.id}`);
  assert.deepEqual({ ...u, requestId: undefined }, { id: u.id, name: 'Ada', email: 'ada@example.org', createdAt: NOW.toISOString(), requestId: undefined });
  assert.deepEqual(rows.get(u.id), { id: u.id, name: 'Ada', email: 'ada@example.org', createdAt: NOW.toISOString() });
});

test('createUser: base64-encoded body', async () => {
  const b = Buffer.from(JSON.stringify({ name: 'Ada', email: 'ada@example.org' })).toString('base64');
  const res = await setup().h.createUser(ev({ body: b, isBase64Encoded: true }));
  assert.equal(res.statusCode, 201);
});

for (const [why, b] of [
  ['no body', undefined],
  ['empty body', ''],
  ['invalid JSON', '{"name": "Ada",'],
  ['a JSON array', '[]'],
  ['JSON null', 'null'],
  ['missing email', JSON.stringify({ name: 'Ada' })],
  ['missing name', JSON.stringify({ email: 'ada@example.org' })],
  ['blank name', JSON.stringify({ name: '  ', email: 'ada@example.org' })],
  ['name not a string', JSON.stringify({ name: 42, email: 'ada@example.org' })],
  ['invalid email', JSON.stringify({ name: 'Ada', email: 'not-an-email' })],
  ['name too long', JSON.stringify({ name: 'x'.repeat(101), email: 'ada@example.org' })],
]) {
  test(`createUser: ${why} is a 400 and nothing is stored`, async () => {
    const { h, rows } = setup();
    const res = await h.createUser(ev({ body: b }));
    assert.equal(res.statusCode, 400);
    assert.equal(typeof body(res).error, 'string');
    assert.equal(rows.size, 0);
  });
}

test('createUser: logs the id, never name or email', async () => {
  const { h, lines } = setup();
  await h.createUser(ev({ body: JSON.stringify({ name: 'Ada', email: 'ada@example.org' }) }));
  const text = JSON.stringify(lines);
  assert.match(text, /user created/);
  assert.doesNotMatch(text, /Ada|ada@example/);
});

test('createUser: a database error is a 500 without internals, logged with the requestId', async () => {
  const lines = [];
  const res = await setup({
    db: { put: async () => { throw new Error('connect ECONNREFUSED 10.0.0.1:443'); } },
    logger: { log: () => {}, error: (l) => lines.push(JSON.parse(l)) },
  }).h.createUser(ev({ body: JSON.stringify({ name: 'Ada', email: 'ada@example.org' }) }));
  assert.equal(res.statusCode, 500);
  assert.deepEqual(body(res), { error: 'Internal server error', requestId: 'req-1' });
  assert.equal(lines[0].level, 'error');
  assert.equal(lines[0].requestId, 'req-1');
  assert.match(lines[0].detail, /ECONNREFUSED/);
});

test('createUser: two users get different ids', async () => {
  const { h } = setup({ newId: undefined });
  const mk = () => h.createUser(ev({ body: JSON.stringify({ name: 'A', email: 'a@example.org' }) }));
  const [a, b] = await Promise.all([mk(), mk()]);
  assert.notEqual(body(a).id, body(b).id);
});

test('getUser: returns the stored user', async () => {
  const { h } = setup();
  const created = body(await h.createUser(ev({ body: JSON.stringify({ name: 'Ada', email: 'ada@example.org' }) })));
  const res = await h.getUser(ev({ pathParameters: { id: created.id } }));
  assert.equal(res.statusCode, 200);
  assert.equal(body(res).name, 'Ada');
});

test('getUser: unknown id and malformed id are 404', async () => {
  const { h } = setup();
  assert.equal((await h.getUser(ev({ pathParameters: { id: ID } }))).statusCode, 404);
  assert.equal((await h.getUser(ev({ pathParameters: { id: '123' } }))).statusCode, 404);
  assert.equal((await h.getUser(ev())).statusCode, 404);
});

test('listUsers: pages through all users with nextToken', async () => {
  const { h } = setup();
  for (let i = 0; i < 5; i++) {
    await h.createUser(ev({ body: JSON.stringify({ name: `U${i}`, email: `u${i}@example.org` }) }));
  }
  const seen = [];
  let token;
  do {
    const res = await h.listUsers(ev({ queryStringParameters: { limit: '2', ...(token && { nextToken: token }) } }));
    assert.equal(res.statusCode, 200);
    const b = body(res);
    seen.push(...b.items.map((u) => u.name));
    token = b.nextToken;
  } while (token);
  assert.deepEqual(seen.sort(), ['U0', 'U1', 'U2', 'U3', 'U4']);
});

for (const limit of ['0', '101', 'abc', '1.5']) {
  test(`listUsers: limit=${limit} is a 400`, async () => {
    assert.equal((await setup().h.listUsers(ev({ queryStringParameters: { limit } }))).statusCode, 400);
  });
}

test('listUsers: a broken nextToken is a 400', async () => {
  assert.equal((await setup().h.listUsers(ev({ queryStringParameters: { nextToken: '%%%' } }))).statusCode, 400);
});
