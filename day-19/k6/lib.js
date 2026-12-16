// Shared by the k6 scripts. TARGET is a service in compose.yml: improved (default) or baseline.
import http from 'k6/http';
import { check } from 'k6';

export const TARGET = __ENV.TARGET || 'improved';
export const BASE_URL = __ENV.BASE_URL || `http://${TARGET}:3000`;

// One GET, tagged with the endpoint, and checked: status 200 and a JSON body.
export function hit(endpoint) {
  const res = http.get(`${BASE_URL}/${endpoint}`, { tags: { name: `/${endpoint}`, endpoint } });
  check(res, {
    'status is 200': (r) => r.status === 200,
    'body is JSON': (r) => (r.headers['Content-Type'] || '').startsWith('application/json'),
  });
  return res;
}

// A fixed number of requests per second, whatever the response time (open model). A load test
// with VUs that wait for each response sends less load the slower the app gets.
export function rate(rps, duration, extra = {}) {
  return {
    executor: 'constant-arrival-rate',
    rate: rps,
    timeUnit: '1s',
    duration,
    preAllocatedVUs: Math.max(5, Math.ceil(rps / 10)),
    maxVUs: Math.max(50, rps * 2),
    ...extra,
  };
}
