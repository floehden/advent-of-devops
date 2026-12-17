import { fileURLToPath } from 'node:url';
import { createApp } from './app.js';
import { loadConfig } from './config.js';

export function start(config = loadConfig()) {
  const server = createApp().listen(config.port, () => {
    console.log(`listening on port ${server.address().port} (${config.nodeEnv})`);
  });

  // Containers stop with SIGTERM: finish open requests, then exit.
  const shutdown = (signal) => {
    console.log(`${signal} received, closing`);
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(1), 10_000).unref();
  };
  process.once('SIGTERM', shutdown);
  process.once('SIGINT', shutdown);

  return server;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  start();
}
