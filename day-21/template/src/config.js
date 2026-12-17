// All configuration comes from the environment (twelve-factor). Invalid values stop the start
// instead of surfacing later as odd behaviour.
const LOG_LEVELS = ['debug', 'info', 'warn', 'error'];

export function loadConfig(env = process.env) {
  const port = env.PORT === undefined || env.PORT === '' ? 3000 : Number(env.PORT);
  if (!Number.isInteger(port) || port < 0 || port > 65535) {
    throw new Error(`PORT must be an integer from 0 (any free port) to 65535, got "${env.PORT}"`);
  }

  const logLevel = env.LOG_LEVEL || 'info';
  if (!LOG_LEVELS.includes(logLevel)) {
    throw new Error(`LOG_LEVEL must be one of ${LOG_LEVELS.join(', ')}, got "${logLevel}"`);
  }

  return {
    port,
    logLevel,
    nodeEnv: env.NODE_ENV || 'development',
  };
}
