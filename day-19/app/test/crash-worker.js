'use strict';
// For pool.test.js: throws on the first task.
const { parentPort } = require('node:worker_threads');

parentPort.on('message', () => { throw new Error('boom'); });
