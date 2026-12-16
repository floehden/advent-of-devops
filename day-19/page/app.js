const express = require('express');
const app = express();
const port = process.env.PORT || 3000;

// Simulate database queries with varying latency
const simulateDbQuery = (ms) => {
  return new Promise(resolve => setTimeout(resolve, ms));
};

// Fast endpoint
app.get('/fast', (req, res) => {
  res.json({ message: 'Fast response', timestamp: Date.now() });
});

// Slow endpoint (simulates database query)
app.get('/slow', async (req, res) => {
  await simulateDbQuery(500);
  res.json({ message: 'Slow response', timestamp: Date.now() });
});

// CPU intensive endpoint
app.get('/cpu', (req, res) => {
  let result = 0;
  for (let i = 0; i < 1000000; i++) {
    result += Math.sqrt(i);
  }
  res.json({ result, timestamp: Date.now() });
});

// Endpoint with random delays
app.get('/variable', async (req, res) => {
  const delay = Math.random() * 1000;
  await simulateDbQuery(delay);
  res.json({ delay, timestamp: Date.now() });
});

// Health check
app.get('/health', (req, res) => {
  res.json({ status: 'healthy' });
});

app.listen(port, () => {
  console.log(`Server running on port ${port}`);
});
