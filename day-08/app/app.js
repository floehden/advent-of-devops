// Sample app from the Day 8 page. One addition: graceful shutdown on SIGTERM (at the end).
const express = require('express');
const app = express();
const port = process.env.PORT || 3000;
const appName = process.env.APP_NAME || 'MyApp';
const version = process.env.VERSION || '1.0.0';

let healthy = true;
let ready = false;

// Simulate startup time
setTimeout(() => {
  ready = true;
  console.log('Application is ready!');
}, 5000);

app.get('/', (req, res) => {
  res.json({
    app: appName,
    version: version,
    hostname: require('os').hostname(),
    uptime: process.uptime(),
    timestamp: new Date().toISOString()
  });
});

app.get('/health', (req, res) => {
  if (healthy) {
    res.status(200).json({ status: 'healthy' });
  } else {
    res.status(503).json({ status: 'unhealthy' });
  }
});

app.get('/ready', (req, res) => {
  if (ready) {
    res.status(200).json({ status: 'ready' });
  } else {
    res.status(503).json({ status: 'not ready' });
  }
});

// Endpoint to toggle health (for testing)
app.post('/health/toggle', (req, res) => {
  healthy = !healthy;
  res.json({ healthy });
});

const server = app.listen(port, () => {
  console.log(`${appName} v${version} listening on port ${port}`);
});

// Kubernetes stops a pod with SIGTERM and kills it with SIGKILL after
// terminationGracePeriodSeconds. Node running as PID 1 has no default handler for SIGTERM,
// so without this the signal is ignored and every pod stop waits the full grace period.
// The preStop hook in the Deployment has already waited for the Service to stop sending
// new requests; here we finish the requests in flight and exit.
process.on('SIGTERM', () => {
  console.log('SIGTERM received, closing server');
  ready = false;
  server.close(() => process.exit(0));
  server.closeIdleConnections(); // keep-alive connections would hold close() open
  setTimeout(() => process.exit(1), 10000).unref(); // safety net for hanging requests
});
