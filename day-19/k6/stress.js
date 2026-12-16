// Stress test: /cpu at increasing fixed rates, one step after the other (STEP, default 20s each).
// Each step is a scenario with its own thresholds; the capacity is the highest step that still
// passes: p95 < 500 ms, < 1% errors, and at most 0.1% of the requests dropped. A dropped request
// is one k6 couldn't send because all 400 VUs were still waiting for answers: beyond capacity,
// that's where the overload shows, while the p95 of the requests that did go out stays flat.
// Failing steps are the point of the test, so k6 exits non-zero; report.sh reads the steps.
import { hit, rate } from './lib.js';

const STEP = __ENV.STEP || '20s';
const steps = (__ENV.STEPS || '200,400,600,800,1000,1200,1400,1600,2000').split(',').map(Number);
const secs = parseInt(STEP, 10);

const scenarios = {};
const thresholds = {};
steps.forEach((rps, i) => {
  const name = `rps_${String(rps).padStart(4, '0')}`;
  scenarios[name] = rate(rps, STEP, { exec: 'run', startTime: `${i * secs}s`, maxVUs: 400 });
  thresholds[`http_req_duration{scenario:${name}}`] = ['p(95)<500'];
  thresholds[`http_req_failed{scenario:${name}}`] = ['rate<0.01'];
  thresholds[`dropped_iterations{scenario:${name}}`] = [`count<${Math.max(1, Math.ceil(rps * secs * 0.001))}`];
});

export const options = { scenarios, thresholds };

export function run() {
  hit('cpu');
}
