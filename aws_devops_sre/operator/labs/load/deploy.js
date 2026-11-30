// Steady load while you deploy. Counts every response that is not a 200.
// Run:  ./day02/k6.sh deploy [RATE=20] [DURATION=4m] [SLOW_MS=0]
//   RATE      requests per second to GET /            (default 20)
//   DURATION  how long to keep going                    (default 4m)
//   SLOW_MS   if above 0, also send one GET /slow?ms=SLOW_MS every 5 seconds (default 0 = off)
// k6 exits with status 99 when at least one request was not a 200 (threshold below).
import http from 'k6/http';
import { Counter } from 'k6/metrics';

const TARGET = __ENV.TARGET;
const RATE = parseInt(__ENV.RATE || '20', 10);
const DURATION = __ENV.DURATION || '4m';
const SLOW_MS = parseInt(__ENV.SLOW_MS || '0', 10);

const bad = new Counter('not_200');
const codes = {};
[200, 400, 404, 500, 502, 503, 504, 0].forEach((c) => { codes[c] = new Counter('resp_' + c); });
const other = new Counter('resp_other');

const scenarios = {
  steady: {
    executor: 'constant-arrival-rate', rate: RATE, timeUnit: '1s', duration: DURATION,
    preAllocatedVUs: 20, maxVUs: 200, exec: 'steady',
  },
};
if (SLOW_MS > 0) {
  scenarios.slow = {
    executor: 'constant-arrival-rate', rate: 1, timeUnit: '5s', duration: DURATION,
    preAllocatedVUs: 5, maxVUs: 50, exec: 'slow',
  };
}

export const options = {
  scenarios: scenarios,
  thresholds: { not_200: ['count==0'] },
  discardResponseBodies: true,
};

function record(res) {
  const c = res.status;
  if (codes[c]) codes[c].add(1); else other.add(1);
  if (c !== 200) bad.add(1);
}

export function steady() {
  record(http.get(TARGET + '/', { tags: { name: 'root' } }));
}

export function slow() {
  record(http.get(TARGET + '/slow?ms=' + SLOW_MS, { tags: { name: 'slow' }, timeout: (SLOW_MS + 30000) + 'ms' }));
}

function n(data, name) {
  const m = data.metrics[name];
  return m && m.values && m.values.count ? m.values.count : 0;
}

export function handleSummary(data) {
  const total = data.metrics.http_reqs.values.count;
  const p95 = data.metrics.http_req_duration.values['p(95)'];
  let t = '\n===== deploy.js result =====\n';
  t += 'requests: ' + total + '   not 200: ' + n(data, 'not_200') + '   p95 ms: ' + Math.round(p95) + '\n';
  [200, 400, 404, 500, 502, 503, 504, 0].forEach((c) => {
    const k = n(data, 'resp_' + c);
    if (k > 0) t += '  status ' + (c === 0 ? '0 (no response, connection error or timeout)' : c) + ': ' + k + '\n';
  });
  if (n(data, 'resp_other') > 0) t += '  other status codes: ' + n(data, 'resp_other') + '\n';
  t += 'ended (UTC): ' + new Date().toISOString() + '\n';
  return { stdout: t };
}
