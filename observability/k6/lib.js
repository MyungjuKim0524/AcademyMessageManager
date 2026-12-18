// Shared helpers for the observability experiment (docs/experiments/observability-capacity-plan.md).
//
// Synthetic load against the LOCAL API only. The staff account comes from the environment
// (LOAD_EMAIL / LOAD_PASSWORD) and is never written to a file or printed.
//
// Login happens once, in setup(); every VU reuses that session and CSRF token (the login limiter
// allows 20 attempts per IP, so a login per iteration would measure the limiter, not the API).
// Cookies are sent as an explicit header: the API sets them with `Secure`, which a plain-HTTP
// local run would otherwise make k6's cookie jar drop.
import http from 'k6/http';
import { check, fail, sleep } from 'k6';
import { Counter } from 'k6/metrics';

// 409 (VERSION_CONFLICT on a shared lesson, an upload confirm that lost the race) is the system
// working as designed, counted separately below; keep it out of http_req_failed so that metric
// still means "something broke" (5xx, 4xx other than 409, network errors).
http.setResponseCallback(http.expectedStatuses({ min: 200, max: 299 }, 409));

export const BASE_URL = (__ENV.BASE_URL || 'http://host.docker.internal:8000').replace(/\/$/, '');
const SESSION_COOKIE = __ENV.SESSION_COOKIE || 'academy_session';
const CSRF_COOKIE = __ENV.CSRF_COOKIE || 'academy_csrf';

// Tagged so a run can be filtered by what was asked rather than by URL (which holds ids).
export const attendanceConflicts = new Counter('attendance_version_conflicts');
export const poolUnavailable = new Counter('database_unavailable_responses');

export function requireEnv(name) {
  const value = __ENV[name];
  if (!value) fail(`${name} must be set (see observability/README.md)`);
  return value;
}

function jsonHeaders(auth) {
  const headers = { 'Content-Type': 'application/json' };
  if (auth) {
    headers.Cookie = `${SESSION_COOKIE}=${auth.session}; ${CSRF_COOKIE}=${auth.csrf}`;
    headers['X-CSRF-Token'] = auth.csrf;
  }
  return headers;
}

export function login() {
  const res = http.post(
    `${BASE_URL}/api/auth/login`,
    JSON.stringify({ email: requireEnv('LOAD_EMAIL'), password: requireEnv('LOAD_PASSWORD') }),
    { headers: jsonHeaders(null), tags: { name: 'login' } },
  );
  const session = res.cookies[SESSION_COOKIE];
  const csrf = res.cookies[CSRF_COOKIE];
  if (res.status !== 200 || !session || !csrf) {
    // Status only: the body may name the account.
    fail(`login failed (HTTP ${res.status}); is the API running with the test DB seeded?`);
  }
  return { session: session[0].value, csrf: csrf[0].value };
}

// Tag by route template, like the server's own metrics: ids never become tag values.
export function get(auth, path, name) {
  return http.get(`${BASE_URL}${path}`, { headers: jsonHeaders(auth), tags: { name } });
}

export function put(auth, path, body, name) {
  return http.put(`${BASE_URL}${path}`, JSON.stringify(body), {
    headers: jsonHeaders(auth),
    tags: { name },
  });
}

export function post(auth, path, body, name) {
  return http.post(`${BASE_URL}${path}`, body === null ? null : JSON.stringify(body), {
    headers: jsonHeaders(auth),
    tags: { name },
  });
}

// multipart: the Content-Type (with boundary) must be left to k6, so no JSON header here.
export function postForm(auth, path, form, name) {
  return http.post(`${BASE_URL}${path}`, form, {
    headers: {
      Cookie: `${SESSION_COOKIE}=${auth.session}; ${CSRF_COOKIE}=${auth.csrf}`,
      'X-CSRF-Token': auth.csrf,
    },
    tags: { name },
  });
}

// Today's lesson in every active class (the call creates it if missing and is otherwise a read),
// plus the roster that attendance saves need. Returns [{ lessonId, rows: [{enrollmentId, version}] }].
export function discoverLessons(auth) {
  const listed = get(auth, '/api/classrooms?limit=100', 'setup classrooms');
  if (listed.status !== 200) fail(`classroom list failed (HTTP ${listed.status})`);
  const lessons = [];
  for (const classroom of listed.json('items')) {
    if (!classroom.is_active) continue;
    const today = post(auth, `/api/classrooms/${classroom.id}/lessons/today`, null, 'setup today');
    if (today.status !== 200) continue;
    const lessonId = today.json('lesson.id');
    const roster = get(auth, `/api/lessons/${lessonId}/attendance`, 'setup roster');
    if (roster.status !== 200) continue;
    const rows = roster.json('items').filter((row) => row.eligible);
    if (rows.length > 0) lessons.push({ classroomId: classroom.id, lessonId, size: rows.length });
  }
  if (lessons.length === 0) {
    fail('no class with enrolled students found; seed the test DB first (observability/README.md)');
  }
  return lessons;
}

// One read-modify-write of a lesson's attendance, the way the screen does it: load the roster,
// flip PRESENT <-> LATE for everyone, save with the versions just read. Another VU saving the same
// lesson in between makes the server answer 409 VERSION_CONFLICT; that is counted, not failed,
// because it is the optimistic lock doing its job, not an error of the system under test.
export function saveAttendance(auth, lessonId) {
  const roster = get(auth, `/api/lessons/${lessonId}/attendance`, 'attendance load');
  if (!check(roster, { 'attendance load 200': (r) => r.status === 200 })) return roster;
  const items = roster
    .json('items')
    .filter((row) => row.eligible)
    .map((row) => ({
      enrollment_id: row.enrollment_id,
      status: row.record && row.record.status === 'PRESENT' ? 'LATE' : 'PRESENT',
      ...(row.record ? { version: row.record.version } : {}),
    }));
  const saved = put(auth, `/api/lessons/${lessonId}/attendance`, { items }, 'attendance save');
  if (saved.status === 409) {
    attendanceConflicts.add(1);
  } else {
    check(saved, { 'attendance save 200': (r) => r.status === 200 });
  }
  if (saved.status === 503) poolUnavailable.add(1);
  return saved;
}

// Pause between iterations of one VU. Small on purpose: this measures capacity, so "VU n" means
// roughly n requests in flight, not n people clicking. Override with THINK_MS.
export function think() {
  sleep(Number(__ENV.THINK_MS || 300) / 1000);
}

const READS = [
  (auth, lessons) => get(auth, '/api/classrooms?limit=100', 'classrooms'),
  (auth, lessons) => get(auth, '/api/students?limit=50', 'students'),
  (auth, lessons) => {
    const l = lessons[Math.floor(Math.random() * lessons.length)];
    return get(auth, `/api/lessons/${l.lessonId}/attendance`, 'attendance load');
  },
  (auth, lessons) => {
    const l = lessons[Math.floor(Math.random() * lessons.length)];
    return get(auth, `/api/classrooms/${l.classroomId}/lessons?limit=20`, 'lessons');
  },
  (auth, lessons) => {
    const l = lessons[Math.floor(Math.random() * lessons.length)];
    return get(auth, `/api/analytics/watchlist?classroom_id=${l.classroomId}`, 'watchlist');
  },
];

// S1's mix: 70% reads, 30% attendance saves. A VU always saves the same lesson, so with fewer
// lessons than VUs some saves meet each other (counted as attendance_version_conflicts).
export function mixedWorkload(data) {
  const { auth, lessons } = data;
  if (Math.random() < 0.3) {
    saveAttendance(auth, lessons[(__VU - 1) % lessons.length].lessonId);
  } else {
    const res = READS[Math.floor(Math.random() * READS.length)](auth, lessons);
    check(res, { 'read 200': (r) => r.status === 200 });
    if (res.status === 503) poolUnavailable.add(1);
  }
  think();
}

// Business date (Korea) like the server's business_today(): the upload and the lessons use it.
export function businessToday() {
  return new Date(Date.now() + 9 * 3600 * 1000).toISOString().slice(0, 10);
}

// Writes the k6 summary to the mounted results folder (D: drive) as well as stdout, one file per
// run. Two runs per scenario are required by the plan (section 8): never average them.
export function summaryTo(scenario, data) {
  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  return {
    stdout: textSummaryLine(scenario, data),
    [`/results/${scenario}-${stamp}.json`]: JSON.stringify(data, null, 2),
  };
}

function textSummaryLine(scenario, data) {
  const d = data.metrics.http_req_duration ? data.metrics.http_req_duration.values : {};
  const f = data.metrics.http_req_failed ? data.metrics.http_req_failed.values : {};
  const n = data.metrics.http_reqs ? data.metrics.http_reqs.values : {};
  const fmt = (v) => (v === undefined ? 'n/a' : v.toFixed(1));
  return (
    `\n[${scenario}] requests=${n.count} rate=${fmt(n.rate)}/s ` +
    `p50=${fmt(d.med)}ms p95=${fmt(d['p(95)'])}ms p99=${fmt(d['p(99)'])}ms ` +
    `failed=${fmt(f.rate * 100)}%\n` +
    'Local synthetic load, not production performance. Record the dashboard numbers too.\n'
  );
}
