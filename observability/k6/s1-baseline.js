// S1 baseline: VU 1 -> 5 -> 10 -> 20 -> 40, STEP_SECONDS (default 120) per level, 70% reads and
// 30% attendance saves. Tests H1 (p95 < 300 ms at <= 5 VUs) and H2 (pool saturation above 10).
//
//   docker compose -f compose.observability.yml --profile k6 run --rm k6 run /scripts/s1-baseline.js
//
// Smoke run: -e LEVELS=1,3 -e STEP_SECONDS=15. Record every real run (two per scenario).
import { discoverLessons, login, mixedWorkload, summaryTo } from './lib.js';

const levels = (__ENV.LEVELS || '1,5,10,20,40').split(',').map(Number);
const step = Number(__ENV.STEP_SECONDS || 120);
const ramp = Math.min(10, Math.floor(step / 3));

export const options = {
  scenarios: {
    baseline: {
      executor: 'ramping-vus',
      startVUs: 0,
      // A short ramp, then a flat hold: the dashboard reads each level as a plateau.
      stages: levels.flatMap((target) => [
        { duration: `${ramp}s`, target },
        { duration: `${step - ramp}s`, target },
      ]),
      gracefulRampDown: '10s',
    },
  },
  // No pass/fail thresholds: the run measures, and the criteria are fixed in the plan (section 9).
  summaryTrendStats: ['avg', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

export function setup() {
  const auth = login();
  return { auth, lessons: discoverLessons(auth) };
}

export default function (data) {
  mixedWorkload(data);
}

export function handleSummary(data) {
  return summaryTo('s1-baseline', data);
}
