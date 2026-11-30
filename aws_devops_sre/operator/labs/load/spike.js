// A sudden jump: 1 request/s, then PEAK within 10 seconds, hold 3 minutes, back to 1/s.
// Run:  ./day02/k6.sh spike [PEAK=8] [BURN_MS=300] [KIND=burn]
// Same arguments as ramp.js. Total about 5 minutes 20 seconds.
import http from 'k6/http';

const TARGET = __ENV.TARGET;
const PEAK = parseInt(__ENV.PEAK || '8', 10);
const BURN_MS = parseInt(__ENV.BURN_MS || '300', 10);
const KIND = __ENV.KIND || 'burn';
const path = (KIND === 'slow' ? '/slow?ms=' : '/burn?ms=') + BURN_MS;

export const options = {
  scenarios: {
    spike: {
      executor: 'ramping-arrival-rate', startRate: 1, timeUnit: '1s',
      preAllocatedVUs: 40, maxVUs: 400,
      stages: [
        { target: 1, duration: '1m' },
        { target: PEAK, duration: '10s' },
        { target: PEAK, duration: '3m' },
        { target: 1, duration: '10s' },
        { target: 1, duration: '1m' },
      ],
    },
  },
  discardResponseBodies: true,
};

export default function () {
  http.get(TARGET + path, { tags: { name: KIND } });
}

export function handleSummary(data) {
  const d = data.metrics.http_req_duration.values;
  const f = data.metrics.http_req_failed.values.rate;
  let t = '\n===== spike.js result =====\n';
  t += 'profile: 1/s -> ' + PEAK + '/s in 10 s, path ' + path + '\n';
  t += 'requests: ' + data.metrics.http_reqs.values.count + '   failed: ' + (f * 100).toFixed(2) + '%\n';
  t += 'latency ms: avg ' + Math.round(d.avg) + '  p90 ' + Math.round(d['p(90)']) + '  p95 ' + Math.round(d['p(95)']) + '  max ' + Math.round(d.max) + '\n';
  t += 'ended (UTC): ' + new Date().toISOString() + '  (the run starts 5 min 20 s earlier)\n';
  return { stdout: t };
}
