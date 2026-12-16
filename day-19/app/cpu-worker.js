'use strict';
// Runs on a worker thread: the same calculation as the page's /cpu endpoint.
const { parentPort } = require('node:worker_threads');

parentPort.on('message', ({ id, n }) => {
  let result = 0;
  for (let i = 0; i < n; i++) {
    result += Math.sqrt(i);
  }
  parentPort.postMessage({ id, result });
});
