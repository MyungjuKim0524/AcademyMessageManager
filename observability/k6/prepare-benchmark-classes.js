// One-off preparation for S2: registers the five benchmark classes of docs/BENCHMARK.md through
// the API, as an administrator would in 반 관리. seed_benchmark.py then registers the 60 students,
// but it never creates classes itself. Safe to repeat: existing classes are left alone.
//
//   docker compose -f compose.observability.yml --profile k6 run --rm k6 run /scripts/prepare-benchmark-classes.js
import { fail } from 'k6';
import { get, login, post } from './lib.js';

// Names and types as in backend/scripts/seed_benchmark.py (it checks them again).
const CLASSES = [
  ['고1 토6A', 'REGULAR'],
  ['고1 토6B', 'REGULAR'],
  ['검증고2 토6', 'EXAM_PREP'],
  ['테스트고2 토6', 'EXAM_PREP'],
  ['가짜고2 토6', 'EXAM_PREP'],
];

export const options = { vus: 1, iterations: 1 };

export default function () {
  const auth = login();
  const listed = get(auth, '/api/classrooms?limit=100', 'prepare classrooms');
  if (listed.status !== 200) fail(`classroom list failed (HTTP ${listed.status})`);
  const existing = new Set(listed.json('items').map((c) => c.name));
  for (const [name, classType] of CLASSES) {
    if (existing.has(name)) {
      console.log(`exists: ${name}`);
      continue;
    }
    const res = post(auth, '/api/classrooms', { name, class_type: classType }, 'prepare create');
    if (res.status !== 201) fail(`creating a benchmark class failed (HTTP ${res.status})`);
    console.log(`created: ${name}`);
  }
}
