import { isDeepStrictEqual } from 'node:util';

const finitePositive = value => typeof value === 'number' && Number.isFinite(value) && value > 0;
const owns = (value, key) => value !== null && typeof value === 'object' && Object.hasOwn(value, key);
const allocationCount = value => Number.isSafeInteger(value) && value >= 0;
const measured = row => row?.status === 'ok' && finitePositive(row.timing?.median_ns) && Number.isSafeInteger(row.timing?.samples) && row.timing.samples > 0 && row.timing.evaluations_per_sample === 1 && allocationCount(row.timing.allocations) && allocationCount(row.timing.allocation_bytes);
const observed = row => owns(row, 'observation') && owns(row, 'expected') && isDeepStrictEqual(row.observation, row.expected);
const sameMachine = (first, second) => typeof first?.machine?.cpu === 'string' && first.machine.cpu === second?.machine?.cpu && first.machine.threads === 1 && second.machine?.threads === 1 && first.machine.interactive_threads === 0 && second.machine?.interactive_threads === 0;
const validParameters = report => report?.parameters?.gc_enabled === true && report.parameters.evals === 1 && report.parameters.validate_only === false && finitePositive(report.parameters.seconds) && Number.isSafeInteger(report.parameters.samples) && report.parameters.samples > 0;
const numbers = value => typeof value === 'number' && Number.isFinite(value) ? value.toLocaleString('en-US', { maximumFractionDigits: value < 100 ? 2 : 0 }) : '—';
const ratio = value => finitePositive(value) ? value.toLocaleString('en-US', { maximumSignificantDigits: 4 }) + '×' : '—';
const cell = value => String(value ?? '—').replaceAll('|', '\\|').replace(/[\r\n]+/g, ' ');

function compareBeforeRow(feature, before, after) {
  const previous = before?.features?.[feature.id], current = after?.features?.[feature.id];
  const equal = observed(previous) && observed(current) && isDeepStrictEqual(previous.observation, current.observation) && isDeepStrictEqual(previous.expected, current.expected);
  const status = measured(previous) && measured(current) && equal ? 'ok' : 'failed';
  return {
    id: feature.id, contract: feature.contract, status,
    before_ns: status === 'ok' ? previous.timing.median_ns : null,
    after_ns: status === 'ok' ? current.timing.median_ns : null,
    before_over_after: status === 'ok' ? previous.timing.median_ns / current.timing.median_ns : null,
    before_allocations: status === 'ok' ? previous.timing.allocations : null,
    after_allocations: status === 'ok' ? current.timing.allocations : null,
  };
}

export function compareRefactor(before, after, inventory, configuration) {
  const errors = [];
  if (!before) errors.push('Before-refactor measurements are missing');
  if (before?.revision !== configuration.baseline_commit) errors.push('Before-refactor source does not match the pinned baseline');
  if (!sameMachine(before, after)) errors.push('Before/after measurements did not record the same CPU and execution-thread count');
  if (before?.version !== after?.version || before?.tool_version !== after?.tool_version) errors.push('Before/after Julia toolchains differ');
  if (!isDeepStrictEqual(before?.parameters, after?.parameters)) errors.push('Before/after benchmark settings differ');
  const rows = (inventory?.features ?? []).map(feature => compareBeforeRow(feature, before, after));
  for (const row of rows) if (row.status !== 'ok') errors.push(row.id + ': before/after measured observations differ or are absent');
  return { status: errors.length ? 'failed' : 'passed', baseline_revision: before?.revision, source_revision: after?.revision, errors, rows };
}

function validateComponentRow(row, threshold) {
  const errors = [];
  if (!owns(row, 'expected')) errors.push('common expected descriptor is missing');
  for (const lane of ['cordis', 'components']) {
    if (!measured(row?.[lane])) errors.push(lane + ' is not measured');
    if (!observed(row?.[lane])) errors.push(lane + ' has missing or mismatched observations');
    if (!isDeepStrictEqual(row?.[lane]?.observation, row?.expected)) errors.push(lane + ' differs from the common observation');
    if (!isDeepStrictEqual(row?.[lane]?.expected, row?.expected)) errors.push(lane + ' differs from the common descriptor');
  }
  const relative = errors.length ? null : row.cordis.timing.median_ns / row.components.timing.median_ns;
  return { ...row, status: errors.length ? 'failed' : 'ok', cordis_over_components: relative, within_20_percent: relative === null ? null : relative <= threshold, errors };
}

export function compareComponents(report, after, configuration) {
  const errors = [];
  const expected = ['lookup', 'scoped_lookup', 'lifecycle', 'replacement'].flatMap(category => [1, 8, 32].map(size => category + '-' + size));
  const indexed = new Map((report?.comparisons ?? []).map(row => [row.id, row]));
  if (report?.components_revision !== configuration.components_commit) errors.push('Components reference does not match the pinned revision');
  if (report?.components_source_sha256 !== configuration.components_source_sha256) errors.push('Loaded Components source does not match the pinned content hash');
  if (report?.source_revision !== after?.revision) errors.push('Components comparison source differs from the feature measurements');
  if (!sameMachine(report, after)) errors.push('Components comparison CPU or execution threads differ');
  if (!validParameters(report)) errors.push('Components comparison parameters do not describe GC-enabled single-evaluation measurements');
  if (report?.version !== after?.version || report?.tool_version !== after?.tool_version) errors.push('Components comparison Julia toolchains differ');
  if (indexed.size !== expected.length || indexed.size !== report?.comparisons?.length) errors.push('Components comparison inventory is incomplete or contains duplicate cases');
  const rows = expected.map(id => validateComponentRow(indexed.get(id) ?? { id }, configuration.maximum_components_relative_time));
  for (const row of rows) if (row.status !== 'ok') errors.push(row.id + ': ' + row.errors.join('; '));
  return {
    status: errors.length ? 'failed' : 'passed',
    target_status: errors.length ? 'unmeasured' : rows.every(row => row.within_20_percent) ? 'met' : 'not_met',
    source_revision: report?.source_revision, reference_revision: report?.components_revision,
    reference_source_sha256: report?.components_source_sha256,
    target_ratio: configuration.maximum_components_relative_time,
    measured: rows.filter(row => row.status === 'ok').length,
    within_target: rows.filter(row => row.within_20_percent === true).length,
    methodology: report?.methodology, semantic_differences: report?.semantic_differences,
    errors, rows,
  };
}

export function compareIsolation(report, after) {
  const errors = [];
  const expected = ['logger-replacement', 'diagnostic-failure', 'isolated-replacement', 'package-project-isolation'];
  const indexed = new Map((report?.cases ?? []).map(row => [row.id, row]));
  if (report?.source_revision !== after?.revision) errors.push('Ownership observations describe a different source revision');
  if (!sameMachine(report, after)) errors.push('Ownership observations have different CPU or execution threads');
  if (!validParameters(report)) errors.push('Ownership observations do not describe GC-enabled single-evaluation measurements');
  if (report?.version !== after?.version || report?.tool_version !== after?.tool_version) errors.push('Ownership observations have a different Julia toolchain');
  if (indexed.size !== expected.length || indexed.size !== report?.cases?.length) errors.push('Ownership inventory is incomplete or contains duplicate cases');
  const rows = expected.map(id => indexed.get(id) ?? { id, status: 'missing' });
  for (const row of rows) {
    if (!measured(row)) errors.push(row.id + ': workload is unmeasured');
    if (!observed(row)) errors.push(row.id + ': ownership observation is missing or differs from the contract');
  }
  return { status: errors.length ? 'failed' : 'passed', errors, rows, methodology: report?.methodology, scope: report?.scope };
}

function snapshotErrors(snapshot, label) {
  const errors = [];
  const features = snapshot?.features;
  const count = features?.length;
  if (!Array.isArray(features) || !count || features.some(name => typeof name !== 'string') || new Set(features).size !== count) errors.push(label + ': feature inventory is invalid');
  const metrics = ['files', 'named_methods', 'explicit_returns', 'try_blocks', 'catch_blocks', 'maximum_source_span', 'maximum_control_depth', 'private_cross_feature_references', 'declared_cross_feature_references'];
  if (!snapshot?.summary || metrics.some(key => !allocationCount(snapshot.summary[key]))) errors.push(label + ': source metrics are incomplete');
  if (!Array.isArray(snapshot?.unmapped_files)) errors.push(label + ': unmapped-file inventory is absent');
  if (!Array.isArray(snapshot?.order) || snapshot.order.length !== count || new Set(snapshot.order).size !== count || snapshot.order.some(index => !Number.isInteger(index) || index < 1 || index > count)) errors.push(label + ': feature ordering is invalid');
  for (const key of ['dependency_matrix', 'private_matrix']) {
    const matrix = snapshot?.[key];
    if (!Array.isArray(matrix) || matrix.length !== count || matrix.some(row => !Array.isArray(row) || row.length !== count || row.some(value => !allocationCount(value)))) errors.push(label + ': ' + key + ' is invalid');
  }
  if (!errors.length) {
    const total = snapshot.dependency_matrix.flat().reduce((sum, value) => sum + value, 0);
    const privateCount = snapshot.private_matrix.flat().reduce((sum, value) => sum + value, 0);
    if (privateCount !== snapshot.summary.private_cross_feature_references || total - privateCount !== snapshot.summary.declared_cross_feature_references) errors.push(label + ': matrix counts differ from the source metrics');
    if (snapshot.private_matrix.some((row, i) => row.some((value, j) => value > snapshot.dependency_matrix[i][j]))) errors.push(label + ': private references exceed total dependencies');
  }
  return errors;
}

export function compareArchitecture(report, after, configuration, manifest) {
  const errors = [];
  if (report?.source_revision !== after?.revision) errors.push('Architecture inspection describes a different source revision');
  if (report?.baseline_revision !== configuration.baseline_commit) errors.push('Architecture baseline differs from the pinned revision');
  const shapeErrors = [...snapshotErrors(report?.before, 'Baseline'), ...snapshotErrors(report?.after, 'Current')];
  errors.push(...shapeErrors);
  if (!manifest?.features || !isDeepStrictEqual(report?.after?.features, manifest.features.map(feature => feature.name))) errors.push('Architecture feature inventory differs from the production manifest');
  if (report?.after?.unmapped_files?.length) errors.push('Unmapped production source: ' + report.after.unmapped_files.join(', '));
  if (report?.after?.summary?.private_cross_feature_references !== 0) errors.push('Private cross-feature references remain in the source audit');
  return { ...report, status: errors.length ? 'failed' : 'passed', renderable: shapeErrors.length === 0, errors };
}

export function compactArchitecture(report) {
  const snapshot = value => value ? Object.fromEntries(Object.entries(value).filter(([key]) => !['definitions', 'dependencies', 'public_contracts'].includes(key))) : null;
  return { ...report, before: snapshot(report.before), after: snapshot(report.after) };
}

export function renderRefactor(report, featureRows) {
  const baselineHotspots = new Set(featureRows.filter(row => row.status === 'ok' && row.cordis_over_julia < 1).map(row => row.id));
  const changed = report.rows.filter(row => row.status === 'ok' && (baselineHotspots.has(row.id) || row.before_over_after < 0.8 || row.before_over_after > 1.2));
  return [
    '### Before and after the refactor', '',
    'Both Julia revisions run sequentially on this runner with the same BenchmarkTools settings. The table includes material changes and features still slower than Cordis. All 180 comparisons are retained in latest.json. Before / after above 1 means the refactored workload took less time.', '',
    '| Feature | Before ns | After ns | Before / after | Allocations before | Allocations after |',
    '| --- | ---: | ---: | ---: | ---: | ---: |',
    ...changed.map(row => '| ' + [row.id, numbers(row.before_ns), numbers(row.after_ns), ratio(row.before_over_after), numbers(row.before_allocations), numbers(row.after_allocations)].join(' | ') + ' |'),
  ].join('\n');
}

export function renderComponents(report) {
  return [
    '### Components.jl comparison', '',
    report.within_target + ' / ' + report.rows.length + ' workloads meet the target Cordis.jl / Components.jl ≤ 1.20. Faster Cordis.jl results satisfy the target. These are successful common operations; additional Cordis lifecycle guarantees remain included and are documented in the benchmark guide.', '',
    '| Operation | Chain size | Cordis.jl ns | Components.jl ns | Cordis.jl / Components.jl | ≤ 1.20 | Cordis.jl allocations | Components.jl allocations |',
    '| --- | ---: | ---: | ---: | ---: | --- | ---: | ---: |',
    ...report.rows.map(row => '| ' + [cell(row.category ?? row.id), cell(row.size), row.status === 'ok' ? numbers(row.cordis.timing.median_ns) : '—', row.status === 'ok' ? numbers(row.components.timing.median_ns) : '—', ratio(row.cordis_over_components), row.within_20_percent === null ? 'unmeasured' : row.within_20_percent ? 'yes' : 'no', row.status === 'ok' ? numbers(row.cordis.timing.allocations) : '—', row.status === 'ok' ? numbers(row.components.timing.allocations) : '—'].join(' | ') + ' |'),
  ].join('\n');
}

export function renderArchitecture(report) {
  const before = report?.before?.summary, after = report?.after?.summary;
  if (!before || !after) return '### Feature boundaries\n\nArchitecture measurement unavailable.';
  const metrics = [['Named methods', 'named_methods'], ['Explicit return statements', 'explicit_returns'], ['Try blocks', 'try_blocks'], ['Catch blocks', 'catch_blocks'], ['Maximum method source span', 'maximum_source_span'], ['Maximum control nesting', 'maximum_control_depth'], ['Private references across feature boundaries', 'private_cross_feature_references']];
  return [
    '### Feature boundaries', '',
    'The source-derived DSM separates private implementation coupling from declared protocols. Rows consume columns; each diagonal cell represents one feature. Dynamic dispatch and arbitrary callback effects require the separate ownership and replacement observations described in the architecture document.', '',
    '![Feature dependency structure matrix](benchmark/results/architecture.svg)', '',
    '| Source metric | Before | After |', '| --- | ---: | ---: |',
    ...metrics.map(([label, key]) => '| ' + [label, numbers(before[key]), numbers(after[key])].join(' | ') + ' |'),
  ].join('\n');
}

export function renderIsolation(report) {
  return [
    '### Feature ownership observations', '',
    'Native ownership workloads accompany the source-derived DSM. They use real public operations and retain lifecycle work inside timing. They are additional Julia contracts, separate from the 180 upstream comparisons.', '',
    '| Ownership contract | Status | Julia median ns | Julia allocations |',
    '| --- | --- | ---: | ---: |',
    ...report.rows.map(row => '| ' + [cell(row.id), cell(row.status), measured(row) ? numbers(row.timing.median_ns) : '—', measured(row) ? numbers(row.timing.allocations) : '—'].join(' | ') + ' |'),
  ].join('\n');
}
