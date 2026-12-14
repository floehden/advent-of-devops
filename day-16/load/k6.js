// Load for the autoscaling tests: a constant number of requests per second, whatever the response
// time (constant-arrival-rate), so "requests per second" is what we set. Failed requests are
// counted, not fatal (unlike ab, which stops at the first refused connection).
//
//   TARGET=http://metrics-app/ RATE=50 DURATION=3m [NO_REUSE=1] k6 run k6.js
import http from 'k6/http';

export const options = {
  scenarios: {
    load: {
      executor: 'constant-arrival-rate',
      rate: Number(__ENV.RATE || 50),
      timeUnit: '1s',
      duration: __ENV.DURATION || '3m',
      preAllocatedVUs: Number(__ENV.VUS || 50),
      maxVUs: Number(__ENV.MAX_VUS || 200),
    },
  },
  summaryTrendStats: ['avg', 'p(95)', 'max'],
  // NO_REUSE=1: a new TCP connection per request, like ab or many short-lived clients. With reused
  // (keep-alive) connections, a new pod only gets the connections opened after it's ready: right
  // after a scale-up it had a third of the old pods' CPU, evening out after about 45 s.
  noConnectionReuse: __ENV.NO_REUSE === '1',
};

export default function () {
  http.get(__ENV.TARGET || 'http://metrics-app/', { timeout: '5s' });
}
