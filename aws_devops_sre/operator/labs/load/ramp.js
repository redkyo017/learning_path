// A 12-minute ramp for comparing scaling policies on the SAME profile.
// Run:  ./day02/k6.sh ramp [PEAK=8] [BURN_MS=300] [KIND=burn]
//   PEAK     requests per second at the top (default 8)
//   BURN_MS  CPU burn per request, GET /burn?ms=BURN_MS (default 300)
//   KIND     burn = CPU load (default); slow = sleeping requests, GET /slow?ms=BURN_MS, which use almost no CPU
// Profile: 30 s at 1/s, 2 min up to PEAK, 8 min hold (long enough for a 60-second metric to be seen, alarmed and acted on), 30 s down to 1/s, 1 min at 1/s.
// Why 300 ms: a 0.25 vCPU task is capped by a CPU quota (model: 25 ms of CPU per 100 ms; unmeasured here). /burn stops on the wall clock, so a request gets about 25 ms of CPU per 100 ms of its life.
// Note the unit: k6 calls this "iterations per second", one request each here.
import http from 'k6/http';

const TARGET = __ENV.TARGET;
const PEAK = parseInt(__ENV.PEAK || '8', 10);
const BURN_MS = parseInt(__ENV.BURN_MS || '300', 10);
const KIND = __ENV.KIND || 'burn';
const path = (KIND === 'slow' ? '/slow?ms=' : '/burn?ms=') + BURN_MS;

export const options = {
  scenarios: {
    ramp: {
      executor: 'ramping-arrival-rate', startRate: 1, timeUnit: '1s',
      preAllocatedVUs: 30, maxVUs: 300,
      stages: [
        { target: 1, duration: '30s' },
        { target: PEAK, duration: '2m' },
        { target: PEAK, duration: '8m' },
        { target: 1, duration: '30s' },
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
  let t = '\n===== ramp.js result =====\n';
  t += 'profile: 1/s -> ' + PEAK + '/s, path ' + path + '\n';
  t += 'requests: ' + data.metrics.http_reqs.values.count + '   failed: ' + (f * 100).toFixed(2) + '%\n';
  t += 'latency ms: avg ' + Math.round(d.avg) + '  p90 ' + Math.round(d['p(90)']) + '  p95 ' + Math.round(d['p(95)']) + '  max ' + Math.round(d.max) + '\n';
  t += 'ended (UTC): ' + new Date().toISOString() + '  (the run starts 12 minutes earlier)\n';
  return { stdout: t };
}
