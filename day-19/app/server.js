'use strict';
// The page's app (page/app.js) with the same five endpoints and responses. One change: /cpu runs on
// a pool of worker threads, so a burst of /cpu requests no longer blocks every other request.
const express = require('express');
const { createPool } = require('./pool');

const port = Number(process.env.PORT) || 3000;
// os.availableParallelism() ignores container CPU limits, so the pool size is configured.
const workers = Number(process.env.WORKERS) || 2;
const pool = createPool(workers);

const app = express();
app.disable('x-powered-by');

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

app.get('/fast', (req, res) => {
  res.json({ message: 'Fast response', timestamp: Date.now() });
});

app.get('/slow', async (req, res) => {
  await sleep(500);
  res.json({ message: 'Slow response', timestamp: Date.now() });
});

app.get('/cpu', async (req, res, next) => {
  try {
    const result = await pool.run(1000000);
    res.json({ result, timestamp: Date.now() });
  } catch (err) {
    next(err);
  }
});

app.get('/variable', async (req, res) => {
  const delay = Math.random() * 1000;
  await sleep(delay);
  res.json({ delay, timestamp: Date.now() });
});

app.get('/health', (req, res) => {
  res.json({ status: 'healthy', workers: pool.size, queued: pool.queued() });
});

const server = app.listen(port, () => {
  console.log(`Server running on port ${port} with ${workers} /cpu workers`);
});

// docker stop sends SIGTERM: finish the open requests, then exit.
process.on('SIGTERM', () => {
  server.close(async () => {
    await pool.close();
    process.exit(0);
  });
});
