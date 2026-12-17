import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadConfig } from '../src/config.js';

test('defaults', () => {
  assert.deepEqual(loadConfig({}), { port: 3000, logLevel: 'info', nodeEnv: 'development' });
});

test('values from the environment', () => {
  const config = loadConfig({ PORT: '8080', LOG_LEVEL: 'debug', NODE_ENV: 'production' });
  assert.deepEqual(config, { port: 8080, logLevel: 'debug', nodeEnv: 'production' });
});

test('rejects an invalid port', () => {
  for (const PORT of ['abc', '-1', '70000', '80.5']) {
    assert.throws(() => loadConfig({ PORT }), /PORT must be an integer/);
  }
});

test('rejects an unknown log level', () => {
  assert.throws(() => loadConfig({ LOG_LEVEL: 'verbose' }), /LOG_LEVEL must be one of/);
});
