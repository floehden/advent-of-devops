// Bottleneck test: overload /cpu (CPU_RATE, default 1200 req/s) and measure what happens to
// /fast and /health at the same time. If /cpu blocks the event loop, every endpoint slows down,
// including the health check a load balancer uses.
import { hit, rate } from './lib.js';

const D = __ENV.DURATION || '30s';
const CPU_RATE = Number(__ENV.CPU_RATE || 1200);

export const options = {
  scenarios: {
    cpu: rate(CPU_RATE, D, { exec: 'cpu', maxVUs: 400 }),
    probe_fast: rate(20, D, { exec: 'fast' }),
    probe_health: rate(5, D, { exec: 'health' }),
  },
  thresholds: {
    'http_req_duration{scenario:probe_fast}': ['p(95)<50'],
    'http_req_duration{scenario:probe_health}': ['p(95)<50'],
    'http_req_failed{scenario:probe_fast}': ['rate<0.01'],
  },
};

export function cpu() { hit('cpu'); }
export function fast() { hit('fast'); }
export function health() { hit('health'); }
