// metrics-app: the "application with custom metrics" from the page. Express + prom-client on port
// 3000 with /, /cpu and /metrics, a request counter and a latency histogram. Prometheus scrapes
// /metrics, prometheus-adapter turns http_requests_total into http_requests_per_second per pod, and
// the HPA scales on it.
const express = require('express');
const promClient = require('prom-client');

const app = express();
const port = Number(process.env.PORT || 3000);
const register = new promClient.Registry();
promClient.collectDefaultMetrics({ register });

const httpRequestsTotal = new promClient.Counter({
  name: 'http_requests_total',
  help: 'HTTP requests served (without /metrics and /health)',
  labelNames: ['method', 'route', 'status_code'],
  registers: [register],
});
const httpRequestDuration = new promClient.Histogram({
  name: 'http_request_duration_seconds',
  help: 'HTTP request duration in seconds',
  labelNames: ['method', 'route', 'status_code'],
  buckets: [0.001, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5],
  registers: [register],
});

// A labeled counter has no time series until it's first incremented. Without traffic, the metric
// then doesn't exist at all: prometheus-adapter finds no series and the HPA shows <unknown>. Same
// for every new pod during a scale-up. Create the series of the main routes at start.
for (const route of ['/', '/cpu']) {
  httpRequestsTotal.inc({ method: 'GET', route, status_code: 200 }, 0);
}

// Scrapes (every 15 s) and probes (every 5 s) aren't user traffic: counting them would give every
// pod a floor of ~0.3 requests/s that has nothing to do with load.
const NOT_COUNTED = new Set(['/metrics', '/health']);

app.use((req, res, next) => {
  const end = httpRequestDuration.startTimer();
  res.on('finish', () => {
    // The route pattern, never the raw path: every distinct path would be a new time series.
    const route = req.route ? req.route.path : 'unmatched';
    if (NOT_COUNTED.has(route)) return;
    const labels = { method: req.method, route, status_code: res.statusCode };
    httpRequestsTotal.inc(labels);
    end(labels);
  });
  next();
});

app.get('/', (req, res) => {
  res.json({ message: 'Hello from metrics-app', pod: process.env.HOSTNAME });
});

// Burns CPU for ?ms= milliseconds (default 20, at most 1000): a request that costs CPU, so CPU and
// request rate both rise under load.
app.get('/cpu', (req, res) => {
  const ms = Math.min(Math.max(Number(req.query.ms) || 20, 1), 1000);
  const until = Date.now() + ms;
  let x = 0;
  while (Date.now() < until) x += Math.sqrt(Math.random());
  res.json({ burned_ms: ms, pod: process.env.HOSTNAME, x: Math.round(x) % 10 });
});

app.get('/health', (req, res) => res.send('ok'));

app.get('/metrics', async (req, res) => {
  res.set('Content-Type', register.contentType);
  res.end(await register.metrics());
});

const server = app.listen(port, () => console.log(`metrics-app listening on ${port}`));

// Every scale-down sends SIGTERM: finish open requests, then exit.
process.on('SIGTERM', () => server.close(() => process.exit(0)));
