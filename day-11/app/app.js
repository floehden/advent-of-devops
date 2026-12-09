// Sample app from the Day 11 page ("app-with-metrics.js"). Changes, each marked "Change:" below:
// - the route label is the Express route pattern, or "unmatched": never the raw path
// - more latency buckets, so fast requests (~1 ms) don't all land in the first one (100 ms)
// - active_connections is really requests in flight; renamed, and decremented on "close"
// - JSON log lines (one per request) instead of console.log('INFO: ...')
// - /api/error, to make the error-rate alert testable
// - graceful shutdown on SIGTERM (from Day 8)
const express = require('express');
const promClient = require('prom-client');

const app = express();
const port = process.env.PORT || 3000;

// Change: one JSON object per line. Loki (or jq) can filter on any field, and a multi-line
// message can't be split into several log entries.
function log(level, msg, fields = {}) {
  console.log(JSON.stringify({ time: new Date().toISOString(), level, msg, ...fields }));
}

// Create a Registry to register metrics
const register = new promClient.Registry();

// Add default metrics (CPU, memory, event loop lag, GC, etc.)
promClient.collectDefaultMetrics({ register });

// Custom metrics
const httpRequestDuration = new promClient.Histogram({
  name: 'http_request_duration_seconds',
  help: 'Duration of HTTP requests in seconds',
  labelNames: ['method', 'route', 'status_code'],
  // Change: the page has [0.1, 0.5, 1, 2, 5]. Every fast request then falls into "<= 100 ms" and
  // histogram_quantile() can only say "somewhere below 100 ms" (it interpolates to 50 ms for p50).
  buckets: [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5],
  registers: [register],
});

const httpRequestTotal = new promClient.Counter({
  name: 'http_requests_total',
  help: 'Total number of HTTP requests',
  labelNames: ['method', 'route', 'status_code'],
  registers: [register],
});

// Change: the page calls this active_connections, but it counts requests, not TCP connections
// (one keep-alive connection carries many requests, an idle one carries none).
const httpRequestsInFlight = new promClient.Gauge({
  name: 'http_requests_in_flight',
  help: 'Number of HTTP requests being served',
  registers: [register],
});

// Middleware to track requests
app.use((req, res, next) => {
  const start = process.hrtime.bigint();
  httpRequestsInFlight.inc();

  // Change: "close" instead of "finish". "finish" never fires when the client goes away before
  // the response is sent, and the page's gauge then never goes down again.
  res.on('close', () => {
    httpRequestsInFlight.dec();
    const duration = Number(process.hrtime.bigint() - start) / 1e9;
    // Change: the page uses `req.route?.path || req.path`. For a path no route matches, req.route
    // is undefined and the raw path becomes a label value: every scanner probe or typo
    // (/wp-login.php, /api/data/123, ...) creates new time series, without limit.
    const route = req.route ? req.route.path : 'unmatched';
    const labels = { method: req.method, route, status_code: res.statusCode };
    httpRequestDuration.observe(labels, duration);
    httpRequestTotal.inc(labels);
    // Probes and scrapes every few seconds would drown the log; they're visible as metrics.
    if (route !== '/metrics' && route !== '/health') {
      log(res.statusCode >= 500 ? 'error' : 'info', 'request', {
        ...labels,
        duration_ms: Math.round(duration * 1000),
        aborted: !res.writableFinished,
      });
    }
  });

  next();
});

// Metrics endpoint for Prometheus
app.get('/metrics', async (req, res) => {
  res.set('Content-Type', register.contentType);
  res.end(await register.metrics());
});

// Health check
app.get('/health', (req, res) => {
  res.json({ status: 'healthy' });
});

// Sample endpoints
app.get('/', (req, res) => {
  log('info', 'Home page accessed');
  res.json({ message: 'Hello World', timestamp: new Date().toISOString() });
});

app.get('/api/data', (req, res) => {
  log('info', 'Data endpoint accessed');
  res.json({ data: [1, 2, 3, 4, 5] });
});

app.get('/api/slow', async (req, res) => {
  log('warn', 'Slow endpoint accessed');
  await new Promise((resolve) => setTimeout(resolve, 2000));
  res.json({ message: 'This was slow' });
});

// Change: not on the page. Without any 5xx the error-rate alert can never be tested.
app.get('/api/error', (req, res) => {
  log('error', 'Error endpoint accessed');
  res.status(500).json({ error: 'Something went wrong (on purpose)' });
});

const server = app.listen(port, () => {
  log('info', `Server started on port ${port}`);
});

// Change: from Day 8. Node as PID 1 ignores SIGTERM, so every pod stop would wait the full grace
// period. Finish the requests in flight, then exit.
process.on('SIGTERM', () => {
  log('info', 'SIGTERM received, closing server');
  server.close(() => process.exit(0));
  server.closeIdleConnections();
  setTimeout(() => process.exit(1), 10000).unref();
});
