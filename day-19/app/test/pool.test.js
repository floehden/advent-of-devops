'use strict';
// node --test (in app/): the pool computes what the page's /cpu computes, in parallel, in order.
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { createPool } = require('../pool');

const inline = (n) => { let r = 0; for (let i = 0; i < n; i++) r += Math.sqrt(i); return r; };

test('same result as the inline loop', async () => {
  const pool = createPool(2);
  try {
    assert.equal(await pool.run(1000000), inline(1000000));
  } finally { await pool.close(); }
});

test('more tasks than workers: all finish, each with its own result', async () => {
  const pool = createPool(2);
  try {
    const ns = [10, 20, 30, 40, 50, 60, 70];
    assert.deepEqual(await Promise.all(ns.map((n) => pool.run(n))), ns.map(inline));
    assert.equal(pool.queued(), 0);
  } finally { await pool.close(); }
});

test('the event loop stays free while the workers compute', async () => {
  const pool = createPool(2);
  try {
    const work = Promise.all(Array.from({ length: 20 }, () => pool.run(5000000)));
    const t0 = performance.now();
    await new Promise((r) => setImmediate(r));
    assert.ok(performance.now() - t0 < 20, 'a setImmediate callback waited for the computation');
    await work;
  } finally { await pool.close(); }
});

test('a crashing worker fails its task instead of hanging', async () => {
  const pool = createPool(1, path.join(__dirname, 'crash-worker.js'));
  try {
    await assert.rejects(pool.run(1), /boom/);
  } finally { await pool.close(); }
});
