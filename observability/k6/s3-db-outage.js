// S3 DB outage: 5 VUs of S1's workload for DURATION (default 5m). k6 cannot stop Docker, so the
// outage itself is made by observability/run-s3.ps1 (stops the isolated test PostgreSQL after 2 min,
// starts it again after 1 more). Tests H4: 503 within ~5 s of the stop, recovery without a restart.
//
// Setup needs the database, so start the run with PostgreSQL up. Failures during the outage are
// expected and are what the dashboard and the logs are compared on (plan section 7).
import { discoverLessons, login, mixedWorkload, summaryTo } from './lib.js';

export const options = {
  scenarios: {
    outage: {
      executor: 'constant-vus',
      vus: 5,
      duration: __ENV.DURATION || '5m',
    },
  },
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
  return summaryTo('s3-db-outage', data);
}
