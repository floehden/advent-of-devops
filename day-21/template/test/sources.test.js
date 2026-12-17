import { test } from 'node:test';
import { readdirSync } from 'node:fs';

// Node's coverage only counts files that a test loads: a new module without tests would be
// invisible, and the 80% threshold would still pass. So every source file is loaded here.
// Scripts that act when loaded are tested by running them (see app.test.js).
const SCRIPTS = new Set(['healthcheck.js']);

test('every source file loads', async () => {
  const files = readdirSync(new URL('../src/', import.meta.url), { recursive: true });
  for (const file of files.filter((f) => f.endsWith('.js') && !SCRIPTS.has(f))) {
    await import(`../src/${file}`);
  }
});
