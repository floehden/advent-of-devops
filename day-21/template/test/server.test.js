import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';

// Starts the server as a container would and stops it with SIGTERM.
test('stops cleanly on SIGTERM', async () => {
  const child = spawn(process.execPath, ['src/server.js'], {
    env: { ...process.env, PORT: '0', NODE_ENV: 'test' },
  });
  const exited = once(child, 'exit');
  let output = '';
  await new Promise((resolve, reject) => {
    child.stdout.on('data', (chunk) => {
      output += chunk;
      if (output.includes('listening')) resolve();
    });
    exited.then(() => reject(new Error(`exited before listening: ${output}`)));
  });

  child.kill('SIGTERM');
  const [code] = await exited;

  assert.equal(code, 0);
  assert.match(output, /SIGTERM received, closing/);
});

test('refuses to start with an invalid port', async () => {
  const child = spawn(process.execPath, ['src/server.js'], {
    env: { ...process.env, PORT: 'abc' },
    stdio: 'ignore',
  });
  const [code] = await once(child, 'exit');
  assert.equal(code, 1);
});
