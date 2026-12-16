'use strict';
// The page's handler (page/handler.js, unchanged) on the inputs our handlers are tested with.
// These tests pass when the page's handler behaves as described in the README's comparison: each
// one documents a weakness, it doesn't ask for it.
const test = require('node:test');
const assert = require('node:assert/strict');
const page = require('../page/handler');

// console.log captured for one call.
async function withLogs(fn) {
  const orig = console.log;
  const lines = [];
  console.log = (...args) => lines.push(args.map((a) => (typeof a === 'string' ? a : JSON.stringify(a))).join(' '));
  try { return { result: await fn(), lines }; } finally { console.log = orig; }
}

test('page: the validation checklist invoke (no requestContext) crashes hello', async () => {
  // aws lambda invoke --payload '{"queryStringParameters":{"name":"Test"}}' sends exactly this.
  await assert.rejects(page.hello({ queryStringParameters: { name: 'Test' } }), TypeError);
});

test('page: invalid JSON is an unhandled exception (a 500 from API Gateway), not a 400', async () => {
  await withLogs(() => assert.rejects(page.createUser({ body: '{"name":' }), SyntaxError));
});

test('page: a POST without a body is an unhandled exception too', async () => {
  await withLogs(() => assert.rejects(page.createUser({ body: null }), TypeError));
});

test('page: the client can choose the id and createdAt is the only field it cannot set', async () => {
  const { result } = await withLogs(() =>
    page.createUser({ body: JSON.stringify({ name: 'Eve', email: 'eve@example.com', id: 'admin', role: 'admin' }) }));
  const user = JSON.parse(result.body);
  assert.equal(user.id, 'admin');
  assert.equal(user.role, 'admin');
});

test('page: createUser writes the email address to the log', async () => {
  const { lines } = await withLogs(() =>
    page.createUser({ body: JSON.stringify({ name: 'Ada', email: 'ada@example.com' }) }));
  assert.ok(lines.some((l) => l.includes('ada@example.com')));
});

test('page: any email is accepted, and the error response has no Content-Type', async () => {
  const { result } = await withLogs(() =>
    page.createUser({ body: JSON.stringify({ name: 'X', email: 'not-an-email' }) }));
  assert.equal(result.statusCode, 201);
  const bad = await withLogs(() => page.createUser({ body: '{}' }));
  assert.equal(bad.result.statusCode, 400);
  assert.equal(bad.result.headers, undefined);
});

test('page: getUser returns a user for any id, nothing is stored', async () => {
  const res = await page.getUser({ pathParameters: { id: 'does-not-exist' } });
  assert.equal(res.statusCode, 200);
  assert.equal(JSON.parse(res.body).name, 'John Doe');
});

test('page: only hello sends a CORS header', async () => {
  assert.equal((await page.hello({ requestContext: { requestId: 'r' } })).headers['Access-Control-Allow-Origin'], '*');
  assert.equal((await page.getUser({ pathParameters: { id: '1' } })).headers['Access-Control-Allow-Origin'], undefined);
});

test('page: serverless.yml routes GET /users to handler.listUsers, which does not exist', () => {
  assert.equal(page.listUsers, undefined);
});
