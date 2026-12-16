'use strict';
// The API's logic, without any AWS SDK import: handler.js passes in the real DynamoDB table,
// the tests pass in a fake one.
//
//   GET  /hello?name=…   greeting (no database)
//   POST /users          create a user {name, email}  → 201 + Location
//   GET  /users/{id}     one user                     → 200 or 404
//   GET  /users?limit=…  a page of users              → {items, nextToken}

const crypto = require('node:crypto');

const MAX_NAME = 100;
const MAX_EMAIL = 254;
const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

class BadRequest extends Error {}

function createHandlers({
  db,
  stage = 'dev',
  allowedOrigin = '*',
  now = () => new Date(),
  newId = () => crypto.randomUUID(),
  logger = console,
}) {
  const json = (statusCode, body, headers = {}) => ({
    statusCode,
    headers: {
      'Content-Type': 'application/json',
      'Access-Control-Allow-Origin': allowedOrigin,
      ...headers,
    },
    body: JSON.stringify(body),
  });

  // One JSON object per log line: CloudWatch Logs Insights can filter on its fields.
  const log = (level, msg, fields) =>
    logger[level === 'error' ? 'error' : 'log'](JSON.stringify({ level, msg, stage, ...fields }));

  // Every handler: requestId in each log line and response; a BadRequest becomes a 400, anything
  // else a 500 without internals (the details go to the log, not to the client).
  const wrap = (name, fn) => async (event = {}, context = {}) => {
    const requestId = event.requestContext?.requestId ?? context.awsRequestId ?? null;
    try {
      return await fn(event, { requestId, log: (level, msg, f) => log(level, msg, { handler: name, requestId, ...f }) });
    } catch (err) {
      if (err instanceof BadRequest) return json(400, { error: err.message, requestId });
      log('error', 'unhandled error', { handler: name, requestId, error: err.name, detail: err.message });
      return json(500, { error: 'Internal server error', requestId });
    }
  };

  const parseBody = (event) => {
    if (event.body == null || event.body === '') throw new BadRequest('Request body is required');
    const raw = event.isBase64Encoded ? Buffer.from(event.body, 'base64').toString('utf8') : event.body;
    let data;
    try {
      data = JSON.parse(raw);
    } catch {
      throw new BadRequest('Request body must be valid JSON');
    }
    if (data === null || typeof data !== 'object' || Array.isArray(data)) {
      throw new BadRequest('Request body must be a JSON object');
    }
    return data;
  };

  const hello = wrap('hello', async (event, { requestId, log }) => {
    const name = (event.queryStringParameters?.name ?? 'World').trim() || 'World';
    if (name.length > MAX_NAME) throw new BadRequest(`name must be at most ${MAX_NAME} characters`);
    log('info', 'hello', { nameLength: name.length });
    return json(200, { message: `Hello, ${name}!`, timestamp: now().toISOString(), requestId, stage });
  });

  const createUser = wrap('createUser', async (event, { requestId, log }) => {
    const { name, email } = parseBody(event);
    if (typeof name !== 'string' || !name.trim() || typeof email !== 'string' || !email.trim()) {
      throw new BadRequest('name and email are required');
    }
    if (name.trim().length > MAX_NAME) throw new BadRequest(`name must be at most ${MAX_NAME} characters`);
    if (email.length > MAX_EMAIL || !EMAIL.test(email.trim())) throw new BadRequest('email is not valid');

    const user = { id: newId(), name: name.trim(), email: email.trim().toLowerCase(), createdAt: now().toISOString() };
    await db.put(user);
    // The id only: name and email are personal data and don't belong in logs.
    log('info', 'user created', { userId: user.id });
    return json(201, { ...user, requestId }, { Location: `/users/${user.id}` });
  });

  const getUser = wrap('getUser', async (event, { requestId }) => {
    const id = event.pathParameters?.id ?? '';
    if (!UUID.test(id)) return json(404, { error: 'User not found', requestId });
    const user = await db.get(id);
    if (!user) return json(404, { error: 'User not found', requestId });
    return json(200, { ...user, requestId });
  });

  const listUsers = wrap('listUsers', async (event, { requestId }) => {
    const q = event.queryStringParameters ?? {};
    const limit = q.limit === undefined ? 20 : Number(q.limit);
    if (!Number.isInteger(limit) || limit < 1 || limit > 100) throw new BadRequest('limit must be 1 to 100');
    let startKey;
    if (q.nextToken) {
      try {
        startKey = JSON.parse(Buffer.from(q.nextToken, 'base64url').toString('utf8'));
      } catch {
        throw new BadRequest('nextToken is not valid');
      }
    }
    const { items, lastKey } = await db.list(limit, startKey);
    const nextToken = lastKey ? Buffer.from(JSON.stringify(lastKey)).toString('base64url') : null;
    return json(200, { items, nextToken, requestId });
  });

  return { hello, createUser, getUser, listUsers };
}

module.exports = { createHandlers };
