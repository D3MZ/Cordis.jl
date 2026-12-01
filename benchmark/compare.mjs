import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { compareTimings } from './statistics.mjs';

const [baselinePath, candidatePath, mode] = process.argv.slice(2);
if (!baselinePath || !candidatePath) {
  throw new Error('Usage: node benchmark/compare.mjs BASELINE.json CANDIDATE.json');
}
const read = path => JSON.parse(readFileSync(path, 'utf8'));
const baseline = read(baselinePath), candidate = read(candidatePath);
for (const key of ['version', 'cpu', 'threads']) assert.equal(candidate[key], baseline[key]);
const ids = Object.keys(baseline.features).sort();
assert.equal(ids.length, 10);
assert.deepEqual(Object.keys(candidate.features).sort(), ids);
let wins = 0, regressions = 0;

function compare(id, a, b) {
  assert.equal(a.samples, b.samples);
  const { direction, confidence_interval: ci } = compareTimings(b, a, ids.length + 1);
  assert.notEqual(direction, 'unverified');
  const speedup = a.median_ns / b.median_ns;
  console.log([`${id}:`, `${a.median_ns} → ${b.median_ns} ns`, `${speedup.toFixed(3)}×`, `[${ci.lower.toFixed(3)}, ${ci.upper.toFixed(3)}]`, direction].join('  '));
  return { speedup, direction };
}

console.log('Median times; intervals are simultaneous at 95% across the suite and ten splits.');
for (const id of ids) {
  const before = baseline.features[id], after = candidate.features[id];
  assert.deepEqual(after.observation, before.observation);
  const a = before.timing, b = after.timing;
  const { direction } = compare(id, a, b);
  if (b.median_ns <= 0.9 * a.median_ns && direction === 'faster') wins++;
  if (direction === 'slower') regressions++;
}
const { direction } = compare('Suite', baseline.suite, candidate.suite);
const qualifies = candidate.suite.median_ns < 0.9 * baseline.suite.median_ns && direction === 'faster';
console.log(`Julia suite allocations: ${baseline.suite.allocations} → ${candidate.suite.allocations}; bytes: ${baseline.suite.allocation_bytes} → ${candidate.suite.allocation_bytes}.`);
console.log(`Split improvements of at least 10%: ${wins}; slower splits: ${regressions}.`);
console.log(`Whole-loop median more than 10% lower and interval excludes parity: ${qualifies ? 'yes' : 'no'}.`);
if (mode === '--experiment') {
  console.log(`METRIC suite_ms=${candidate.suite.median_ns / 1e6}`);
  console.log(`METRIC qualified_suite_ms=${qualifies ? candidate.suite.median_ns / 1e6 : 1e9}`);
  console.log(`METRIC qualifying_wins=${wins}`);
  console.log(`METRIC regressions=${regressions}`);
} else if (!qualifies) {
  process.exitCode = 1;
}
