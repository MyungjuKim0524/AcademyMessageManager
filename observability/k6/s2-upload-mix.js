// S2 upload mix: S1's workload at 10 VUs for the whole run, plus UPLOAD_VUS (default 3) VUs that
// upload the benchmark workbook (preview, then confirm) from minute 1 to minute 4. The same run
// therefore shows the other routes before, during and after the uploads (H3).
//
// Needs the benchmark data (docs/BENCHMARK.md: five classes + seed_benchmark.py), otherwise every
// row asks for a "new student" decision, the preview blocks, and the confirm step is skipped.
//
//   docker compose -f compose.observability.yml --profile k6 run --rm k6 run /scripts/s2-upload-mix.js
import { check, sleep } from 'k6';
import http from 'k6/http';
import {
  businessToday,
  discoverLessons,
  login,
  mixedWorkload,
  postForm,
  summaryTo,
} from './lib.js';
import { Counter } from 'k6/metrics';

const UPLOAD_PATH = __ENV.UPLOAD_FILE || '/data/가상학생-60명-5개반-토6.xlsx';
// Read in the init context; every upload VU shares this one buffer.
const workbook = open(UPLOAD_PATH, 'b');

const uploadBlocked = new Counter('upload_preview_blocked');
const uploadConfirmed = new Counter('upload_confirmed');
const uploadConfirmRejected = new Counter('upload_confirm_rejected');

const uploadVus = Number(__ENV.UPLOAD_VUS || 3);

export const options = {
  scenarios: {
    mixed: {
      executor: 'constant-vus',
      exec: 'mixed',
      vus: 10,
      duration: __ENV.MIXED_DURATION || '5m',
    },
    uploads: {
      executor: 'constant-vus',
      exec: 'uploads',
      vus: uploadVus,
      startTime: __ENV.UPLOAD_START || '1m',
      duration: __ENV.UPLOAD_DURATION || '3m',
    },
  },
  summaryTrendStats: ['avg', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

export function setup() {
  const auth = login();
  return { auth, lessons: discoverLessons(auth), day: businessToday() };
}

export function mixed(data) {
  mixedWorkload(data);
}

export function uploads(data) {
  const form = () => ({
    file: http.file(workbook, 'benchmark.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
    lesson_date: data.day,
  });

  const preview = postForm(data.auth, '/api/lesson-uploads/preview', form(), 'upload preview');
  const ok = check(preview, { 'preview 200': (r) => r.status === 200 });
  if (ok && preview.json('can_confirm') === true) {
    const confirm = postForm(data.auth, '/api/lesson-uploads/confirm', form(), 'upload confirm');
    // 409 is a concurrent confirm of the same sheets losing; counted, not a failure of the system.
    if (confirm.status === 200) uploadConfirmed.add(1);
    else uploadConfirmRejected.add(1);
    check(confirm, { 'confirm 200 or 409': (r) => r.status === 200 || r.status === 409 });
  } else if (ok) {
    uploadBlocked.add(1);
  }
  // A person uploads a few times a day: pace the loop so the uploads overlap, not saturate.
  sleep(Number(__ENV.UPLOAD_PAUSE_S || 5));
}

export function handleSummary(data) {
  return summaryTo('s2-upload-mix', data);
}
