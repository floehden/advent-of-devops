// Spike test: /fast at 50 req/s, a jump to SPIKE (default 1000) req/s for 30 s, then back.
// Checks the spike itself and the minute after it: the app must recover, not stay slow.
import { hit, rate } from './lib.js';

const SPIKE = Number(__ENV.SPIKE || 1000);

export const options = {
  scenarios: {
    before: rate(50, '20s', { exec: 'run' }),
    spike: rate(SPIKE, '30s', { exec: 'run', startTime: '20s' }),
    after: rate(50, '30s', { exec: 'run', startTime: '50s' }),
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    'http_req_duration{scenario:spike}': ['p(95)<200'],
    'http_req_duration{scenario:after}': ['p(95)<50'],
    'dropped_iterations{scenario:spike}': [`count<${Math.ceil(SPIKE * 30 * 0.001)}`], // 0.1%
  },
};

export function run() {
  hit('fast');
}
