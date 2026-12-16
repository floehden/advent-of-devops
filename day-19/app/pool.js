'use strict';
// A fixed pool of worker threads with a queue. run() resolves with the worker's result.
const { Worker } = require('node:worker_threads');
const path = require('node:path');

function createPool(size, file = path.join(__dirname, 'cpu-worker.js')) {
  const idle = [];
  const queue = [];
  const pending = new Map();
  let nextId = 0;

  const dispatch = () => {
    while (idle.length > 0 && queue.length > 0) {
      const worker = idle.pop();
      const task = queue.shift();
      pending.set(task.id, { ...task, worker });
      worker.postMessage({ id: task.id, n: task.n });
    }
  };

  const workers = Array.from({ length: size }, () => {
    const w = new Worker(file);
    w.on('message', ({ id, result }) => {
      const task = pending.get(id);
      pending.delete(id);
      idle.push(w);
      task.resolve(result);
      dispatch();
    });
    w.on('error', (err) => {
      // A crashed worker fails its task; the pool continues with the others.
      for (const [id, t] of pending) if (t.worker === w) { pending.delete(id); t.reject(err); }
    });
    idle.push(w);
    return w;
  });

  return {
    size,
    queued: () => queue.length,
    run: (n) => new Promise((resolve, reject) => {
      queue.push({ id: nextId++, n, resolve, reject });
      dispatch();
    }),
    close: () => Promise.all(workers.map((w) => w.terminate())),
  };
}

module.exports = { createPool };
