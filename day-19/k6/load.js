// Load test: the expected traffic mix, every endpoint at once, for DURATION (default 2m).
// Thresholds per endpoint: what the endpoint costs by design plus 100 ms. One p95 over all
// endpoints would mix a fixed 500 ms delay with 1 ms requests and say nothing about either.
import { hit, rate } from './lib.js';

const D = __ENV.DURATION || '2m';
// Requests per second, and the slowest answer expected by design (seconds).
const mix = {
  fast: [100, 0.1],
  cpu: [50, 0.1],
  slow: [20, 0.6],
  variable: [20, 1.0],
};

export const options = {
  // VUs = rate x response time: enough VUs from the start, so k6 doesn't drop requests while it
  // starts more (it did with 5 VUs for /slow and /variable: 17 dropped, on both apps).
  scenarios: Object.fromEntries(Object.entries(mix).map(([ep, [rps, secs]]) =>
    [ep, rate(rps, D, { exec: 'run', env: { ENDPOINT: ep }, preAllocatedVUs: Math.ceil(rps * secs * 1.5) + 5 })])),
  thresholds: {
    http_req_failed: ['rate<0.01'],
    checks: ['rate>0.99'],
    dropped_iterations: ['count<10'], // k6 had no free VU: the app was too slow to keep up
    'http_req_duration{endpoint:fast}': ['p(95)<100'],
    'http_req_duration{endpoint:cpu}': ['p(95)<100'],
    'http_req_duration{endpoint:slow}': ['p(95)<600'], // 500 ms by design
    'http_req_duration{endpoint:variable}': ['p(95)<1100'], // 0-1000 ms by design
  },
};

export function run() {
  hit(__ENV.ENDPOINT);
}
