import { isDeepStrictEqual } from 'node:util';

const cases = {
  'lookup-symbol': 41, 'lookup-string': 41, 'scoped-symbol': 41, 'scoped-string': 41,
  'notify-sparse-8': 1, 'notify-sparse-256': 1, 'notify-sparse-1024': 1, 'notify-dense-256': 257,
};
const geomean = values => Math.exp(values.reduce((sum, value) => sum + Math.log(value), 0) / values.length);
const valid = (row, expected) => row?.observed === expected && row?.expected === expected &&
  Number.isFinite(row.median_ns) && row.median_ns > 0 && Number.isInteger(row.samples) && row.samples >= 30 &&
  Number.isInteger(row.allocation_bytes) && row.allocation_bytes >= 0 &&
  Number.isInteger(row.allocations) && row.allocations >= 0 &&
  Array.isArray(row.raw_ns) && row.raw_ns.length === row.samples;

export function compareOptimization(before, after, baseline, current, refactor, components, configuration) {
  const gate = configuration.optimization_gate;
  const errors = [];
  if (!before || !after || before.revision !== configuration.baseline_commit || after.revision !== current?.revision)
    errors.push('Optimization benchmark revisions do not match the feature lanes');
  for (const key of ['cpu', 'threads', 'interactive_threads', 'julia_version', 'benchmarktools_version', 'seconds', 'samples'])
    if (before?.[key] === undefined || before[key] !== after?.[key]) errors.push('Optimization lane mismatch: ' + key);
  if (before?.threads !== 1 || before?.interactive_threads !== 0 || before?.cpu !== baseline?.machine?.cpu ||
      after?.cpu !== current?.machine?.cpu || before?.julia_version !== baseline?.version ||
      after?.julia_version !== current?.version || before?.benchmarktools_version !== baseline?.tool_version ||
      after?.benchmarktools_version !== current?.tool_version) errors.push('Optimization environment differs from the paired feature environment');
  if (!isDeepStrictEqual(Object.keys(before?.rows ?? {}).sort(), Object.keys(cases).sort()) ||
      !isDeepStrictEqual(Object.keys(after?.rows ?? {}).sort(), Object.keys(cases).sort())) errors.push('Optimization benchmark inventory differs');
  const rows = Object.entries(cases).map(([name, expected]) => {
    const previous = before?.rows?.[name], following = after?.rows?.[name];
    const ok = valid(previous, expected) && valid(following, expected);
    if (!ok) errors.push('Missing or invalid optimization observation: ' + name);
    return { name, status: ok ? 'ok' : 'failed', before_ns: previous?.median_ns, after_ns: following?.median_ns,
      speedup: ok ? previous.median_ns / following.median_ns : null,
      before_bytes: previous?.allocation_bytes, after_bytes: following?.allocation_bytes,
      before_allocations: previous?.allocations, after_allocations: following?.allocations };
  });
  const core = refactor.rows.filter(row => /^[CEV]/.test(row.id));
  if (core.length !== 62 || core.some(row => row.status !== 'ok')) errors.push('Core feature comparison is incomplete');
  const ready = errors.length === 0;
  const sparse_speedup = ready ? geomean(rows.filter(row => ['notify-sparse-256', 'notify-sparse-1024'].includes(row.name)).map(row => row.speedup)) : null;
  const core_relative = ready ? geomean(core.map(row => 1 / row.before_over_after)) : null;
  const core_allocation_ratio = ready ? core.reduce((sum, row) => sum + row.after_allocations, 0) / core.reduce((sum, row) => sum + row.before_allocations, 0) : null;
  const checks = [
    { name: 'Sparse dependency notification geometric mean speedup', measured: sparse_speedup, requirement: '>= ' + gate.minimum_sparse_speedup, pass: ready && sparse_speedup >= gate.minimum_sparse_speedup },
    { name: 'Stable lookup and small/dense notification latency', measured: ready ? Math.max(...rows.filter(row => !['notify-sparse-256', 'notify-sparse-1024'].includes(row.name)).map(row => 1 / row.speedup)) : null, requirement: '<= ' + gate.maximum_small_relative_time, pass: ready && rows.filter(row => !['notify-sparse-256', 'notify-sparse-1024'].includes(row.name)).every(row => 1 / row.speedup <= gate.maximum_small_relative_time) },
    { name: 'Complete core scenario geometric mean relative latency', measured: core_relative, requirement: '<= ' + gate.maximum_core_geomean_relative_time, pass: ready && core_relative <= gate.maximum_core_geomean_relative_time },
    { name: 'Complete core scenario total allocation count ratio', measured: core_allocation_ratio, requirement: '<= ' + gate.maximum_core_allocation_ratio, pass: ready && core_allocation_ratio <= gate.maximum_core_allocation_ratio },
    { name: 'Components comparisons within 20%', measured: components.within_target, requirement: '>= ' + gate.minimum_components_within_target, pass: components.within_target >= gate.minimum_components_within_target },
  ];
  return { status: ready ? 'passed' : 'failed', target_status: ready && checks.every(check => check.pass) ? 'met' : 'not_met', errors, rows, checks, baseline_revision: before?.revision, source_revision: after?.revision };
}

const number = value => Number.isFinite(value) ? value.toLocaleString('en-US', { maximumSignificantDigits: 5 }) : '—';
export function renderOptimization(report) {
  return [
    '### Symbolic service and dependency notification benchmarks', '',
    'Same-run BenchmarkTools measurements against the immediately preceding pinned source. Fixture creation and disposal are outside these kernel timings; all 180 feature scenarios still include their lifecycle work. Independent callbacks retain their within-notification snapshot semantics; the sparse workloads register unrelated pending consumers.', '',
    '| Kernel | Baseline ns | Current ns | Speedup | Baseline bytes | Current bytes | Baseline allocations | Current allocations |',
    '| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |',
    ...report.rows.map(row => '| ' + [row.name, number(row.before_ns), number(row.after_ns), number(row.speedup), number(row.before_bytes), number(row.after_bytes), number(row.before_allocations), number(row.after_allocations)].join(' | ') + ' |'), '',
    '**Performance gate: ' + report.target_status + '**', '',
    '| Criterion | Measured | Required | Pass |', '| --- | ---: | ---: | --- |',
    ...report.checks.map(check => '| ' + [check.name, number(check.measured), check.requirement, check.pass ? 'yes' : 'no'].join(' | ') + ' |'),
  ].join('\n');
}
