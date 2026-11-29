import { readFile, writeFile, rename, mkdir } from 'node:fs/promises';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { isDeepStrictEqual } from 'node:util';
import { execFileSync } from 'node:child_process';
import { architectureSvg, axiomaticSvg, substitutionSvg, unavailableSvg } from './architecture-svg.mjs';
import { verifyEvidence } from './evidence.mjs';

const benchmarkRoot = dirname(fileURLToPath(import.meta.url));
const repositoryRoot = dirname(benchmarkRoot);
const resultsRoot = resolve(benchmarkRoot, 'results');
const errors = [];
const requiredIds = [['C', 24], ['E', 24], ['V', 14], ['L', 37], ['F', 29], ['H', 29], ['A', 12], ['P', 11]]
  .flatMap(([prefix, count]) => Array.from({ length: count }, (_, index) => prefix + String(index + 1).padStart(2, '0')));
const owns = (value, key) => value !== null && typeof value === 'object' && Object.hasOwn(value, key);
const positive = value => typeof value === 'number' && Number.isFinite(value) && value > 0;
const nonnegativeInteger = value => Number.isSafeInteger(value) && value >= 0;
const requirements = ['Service value', 'Event result', 'Log exporter', 'Memory contents', 'Declared consumer'];
const paperObservations = {
  'synchronous-stage-guard': { acquired: [1], reverted: [1], finish: 0, state: 'disposed' },
  'sequence-stage-guard': { acquired: [1], reverted: [1], finish: 0, state: 'disposed' },
  'failure-isolation': { attempts: 1, cleanup: [2, 1], state: 'failed', sibling_state: 'active', sibling_binding: true },
  'committed-cleanup': { order: [['consumer', 11], ['provider', 11]], consumer_state: 'pending', unavailable: true },
  'inverse-idempotence': { reverted: [2, 1] },
  'completed-sequence': { reverted: [3, 2, 1] },
  'reentrant-target': { active: 1, cleanup: 1, state: 'disposed' },
};
const policyObservations = {
  'unrestricted-continuation': { calls: 2 },
  'single-publication-attempt': { attempts: 1, value: 'old', files: ['target'] },
  'admission-exception': { propagated: true, attempts: 1, starts: 0 },
  'inverse-exception': { propagated: true, cleanup: ['failed'], state: 'unloading' },
};
const regressionObservations = {
  'owned-read-position': { transferred: true, position: 3, ended: true },
  'normalized-journal-identifiers': { entries: 1, children: 1, value: 2, remaining_children: 0 },
  'normalized-module-roots': { closure: ['first', 'second'] },
};
const planningObservations = {
  pending: [8, 8, 8], ready: [2, 2, 2], active: [1, 4, 5], changed: [3, 3, 3],
  withdrawn: [3, 3, 3], retiring: [3, 3, 3], retired: [6, 6, 6], failing: [3, 3, 3], failed: [7, 7, 7],
};
const kernelObservations = {
  empty_event_dispatch: null, service_lookup: 42, dependency_epoch: true, owned_byte_read: 42,
  event_dispatch: 1, event_dispatch_float: 2, bound_callable: 7, tracked_callable: 7,
  glob_match: true, glob_miss: false,
  'notify-sparse-8': 1, 'notify-sparse-256': 1, 'notify-sparse-1024': 1, 'notify-dense-256': 257,
};
const zeroAllocationKernels = new Set(['empty_event_dispatch', 'service_lookup', 'dependency_epoch', 'owned_byte_read', 'bound_callable', 'glob_match', 'glob_miss']);
const snapshotKernels = new Set(['notify-sparse-8', 'notify-sparse-256', 'notify-sparse-1024', 'notify-dense-256']);

function namedRows(rows, names, label, key = 'name') {
  const values = Array.isArray(rows) ? rows : [];
  const index = new Map(values.map(row => [row?.[key], row]));
  if (values.length !== names.length || index.size !== names.length || names.some(name => !index.has(name))) errors.push(label + ': incomplete or duplicate case inventory');
  return index;
}
function observedRows(rows, expected, label) {
  const index = namedRows(rows, Object.keys(expected), label);
  for (const [name, observation] of Object.entries(expected)) {
    if (!isDeepStrictEqual(index.get(name)?.observation, observation)) errors.push(label + ': ' + name + ' observation differs');
  }
  return index;
}
function checkMeasurementSource(revision) {
  const git = (...args) => execFileSync('git', args, { cwd: repositoryRoot, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim();
  try {
    if (!/^[a-f0-9]{40}$/.test(revision ?? '')) throw new Error('measurements must identify a clean source commit');
    const head = git('rev-parse', 'HEAD');
    if (revision !== head) {
      git('merge-base', '--is-ancestor', revision, head);
      const changed = git('diff', '--name-only', revision, head).split('\n').filter(Boolean);
      if (changed.some(path => path !== 'README.md' && !path.startsWith('benchmark/results/'))) throw new Error('checkout contains changes after the measured source');
    }
    if (git('status', '--porcelain', '--untracked-files=normal', '--', 'src', 'benchmark', 'Project.toml', 'Manifest.toml', '.github', '.gitignore', ':(exclude)benchmark/results')) throw new Error('measurement source has uncommitted changes');
  } catch (error) {
    errors.push('Measurement source: ' + error.message);
  }
}

async function readJson(filename, label) {
  try { return JSON.parse(await readFile(filename, 'utf8')); }
  catch (error) { errors.push(label + ': ' + error.message); return null; }
}
async function persist(filename, value) {
  await mkdir(dirname(filename), { recursive: true });
  await writeFile(filename + '.tmp', value);
  await rename(filename + '.tmp', filename);
}
const inventory = await readJson(resolve(benchmarkRoot, 'features.json'), 'Feature inventory');
const julia = await readJson(process.env.CORDIS_JULIA_RESULTS ?? resolve(resultsRoot, 'julia.json'), 'Cordis.jl');
const cordis = await readJson(process.env.CORDIS_NODE_RESULTS ?? resolve(resultsRoot, 'node.json'), 'Upstream Cordis');
const manifest = await readJson(resolve(benchmarkRoot, 'architecture.json'), 'Feature ownership');
const architecture = await readJson(process.env.CORDIS_ARCHITECTURE_RESULTS ?? resolve(resultsRoot, 'architecture.json'), 'Source inspection');
const paper = await readJson(process.env.CORDIS_PAPER_RESULTS ?? resolve(resultsRoot, 'paper.json'), 'Paper observations');
const isolation = await readJson(process.env.CORDIS_ISOLATION_RESULTS ?? resolve(resultsRoot, 'isolation.json'), 'Ownership observations');
const kernels = await readJson(process.env.CORDIS_KERNEL_RESULTS ?? resolve(resultsRoot, 'kernels.json'), 'Allocation kernels');
const substitution = await readJson(process.env.CORDIS_SUBSTITUTION_RESULTS ?? resolve(resultsRoot, 'substitution.json'), 'Cross-feature substitutions');
const ownershipReview = await readJson(process.env.CORDIS_OWNERSHIP_REVIEW_RESULTS ?? resolve(resultsRoot, 'ownership-review.json'), 'Reviewed ownership findings');
if (process.env.GITHUB_ACTIONS === 'true') {
  let steps;
  try { steps = JSON.parse(process.env.CORDIS_BENCHMARK_STEPS ?? 'null'); }
  catch (error) { errors.push('Workflow outcomes: ' + error.message); }
  for (const name of ['sourcecheck', 'reference', 'julia', 'cordis', 'kernels', 'isolation', 'architecture', 'paper', 'substitution', 'ownershipreview', 'evidencechecks']) {
    if (steps?.[name]?.outcome !== 'success') errors.push('Workflow step did not succeed: ' + name);
  }
}
const indexed = new Map((inventory?.features ?? []).map(feature => [feature.id, feature]));
if (indexed.size !== requiredIds.length || indexed.size !== inventory?.features?.length || requiredIds.some(id => !indexed.has(id))) errors.push('Feature inventory is incomplete or contains duplicates');

for (const [label, report] of [['Cordis.jl', julia], ['Upstream Cordis', cordis]]) {
  if (report?.reference_commit !== inventory?.reference_commit) errors.push(label + ': reference revision mismatch');
}
for (const [label, report] of [['Cordis.jl', julia], ['Upstream Cordis', cordis], ['Allocation kernels', kernels], ['Ownership observations', isolation]]) {
  if (report?.machine?.threads !== 1 || (owns(report?.machine, 'interactive_threads') && report.machine.interactive_threads !== 0)) errors.push(label + ': execution thread count mismatch');
  if (report?.parameters?.evals !== 1 || report?.parameters?.gc_enabled !== true) errors.push(label + ': invalid measurement parameters');
}
checkMeasurementSource(julia?.revision);
if (julia?.revision !== cordis?.revision) errors.push('Runtime measurements describe different source revisions');
if (julia?.machine?.cpu !== cordis?.machine?.cpu) errors.push('Runtime measurements describe different CPUs');
if (cordis?.parameters?.automatic_environment_proxy !== false) errors.push('Upstream automatic environment proxy must be disabled');
if (!Number.isSafeInteger(julia?.parameters?.minimum_samples) || julia.parameters.minimum_samples !== Math.min(julia.parameters.samples, 5) || julia.parameters.minimum_samples < 1) errors.push('Julia minimum sample count is invalid');

function measuredTiming(timing) {
  return positive(timing?.median_ns) && Number.isSafeInteger(timing?.samples) && timing.samples > 0 && timing.evaluations_per_sample === 1;
}
function measured(row) {
  return row?.status === 'ok' && owns(row, 'observation') && owns(row, 'expected') &&
    isDeepStrictEqual(row.observation, row.expected) && measuredTiming(row.timing);
}
function compactTiming(timing) {
  const keys = ['median_ns', 'minimum_ns', 'p99_ns', 'samples', 'evaluations_per_sample', 'allocation_bytes', 'allocations', 'gc_median_ns'];
  return Object.fromEntries(keys.filter(key => owns(timing, key)).map(key => [key, timing[key]]));
}
function compareFeature(id) {
  const native = julia?.features?.[id], upstream = cordis?.features?.[id];
  const failures = [];
  if (!measured(native)) failures.push('Cordis.jl: ' + (native?.error ?? native?.status ?? 'missing'));
  if (!measured(upstream)) failures.push('Cordis: ' + (upstream?.error ?? upstream?.status ?? 'missing'));
  if (native?.timing?.samples < julia?.parameters?.minimum_samples) failures.push('Cordis.jl: insufficient timing samples');
  if (!isDeepStrictEqual(native?.expected, upstream?.expected) || !isDeepStrictEqual(native?.observation, upstream?.observation)) failures.push('Runtime observations differ');
  if (!nonnegativeInteger(native?.timing?.allocation_bytes) || !nonnegativeInteger(native?.timing?.allocations)) failures.push('Allocation measurements missing');
  const status = failures.length ? 'failed' : 'ok';
  return {
    ...indexed.get(id), status, errors: failures,
    observation: native?.observation, upstream_observation: upstream?.observation,
    julia_timing: measured(native) ? compactTiming(native.timing) : null,
    cordis_timing: measured(upstream) ? compactTiming(upstream.timing) : null,
    cordis_over_julia: status === 'ok' ? upstream.timing.median_ns / native.timing.median_ns : null,
  };
}
const rows = requiredIds.map(compareFeature);
const current = architecture?.after;
if (architecture?.source_revision !== julia?.revision) errors.push('Source inspection revision mismatch');
if (!isDeepStrictEqual(current?.features, manifest?.features?.map(feature => feature.name))) errors.push('Source feature inventory mismatch');
if (current?.unmapped_files?.length !== 0) errors.push('Unowned production source files');
if (current?.summary?.private_cross_feature_references !== 0 || current?.private_references?.length !== 0) errors.push('Private cross-feature references remain or are unmeasured');
if (current?.summary?.foreign_field_mutations !== 0 || current?.foreign_field_mutations?.length !== 0) errors.push('Foreign field mutations remain or are unmeasured');
const sourceFiles = new Set([...(manifest?.entrypoints ?? []), ...(manifest?.features ?? []).flatMap(feature => feature.files)]);
if (current?.summary?.files !== sourceFiles.size) errors.push('Source file inventory is incomplete');
const fields = Array.isArray(current?.field_ownership) ? current.field_ownership : [];
if (!Array.isArray(current?.field_ownership) || current?.summary?.field_mutations !== fields.length ||
  ['owned', 'foreign', 'unresolved'].some(status => current?.summary?.[status + '_field_mutations'] !== fields.filter(row => row.status === status).length)) errors.push('Source field mutation inventory is incomplete');
namedRows(current?.ownership_coverage, manifest?.features?.map(feature => feature.name) ?? [], 'Source ownership coverage', 'feature');
if (paper?.source_revision !== julia?.revision) errors.push('Paper observation revision mismatch');
if (paper?.schema_version !== 2 || !isDeepStrictEqual(paper?.tests, { passed: 108, failed: 0, errored: 0, broken: 0 })) errors.push('Paper assertions did not complete successfully');
observedRows(paper?.paper, paperObservations, 'Paper semantics');
observedRows(paper?.policies, policyObservations, 'Implementation policies');
observedRows(paper?.regressions, regressionObservations, 'Regression witnesses');
const planning = observedRows(paper?.planning, planningObservations, 'Lifecycle planning');
for (const [name, row] of planning) {
  if (row?.allocation_bytes !== 0 || !isDeepStrictEqual(row?.operation_allocation_bytes, [0, 0, 0])) errors.push('Lifecycle planning: ' + name + ' allocates or is unmeasured');
}
const genericNames = ['integer', 'tuple', 'namedtuple', 'struct', 'dictionary'].flatMap(value => ['symbol-' + value, 'string-' + value]);
const genericity = namedRows(paper?.genericity, genericNames, 'Generic replacement');
for (const [name, row] of genericity) {
  const keyType = typeof name === 'string' && name.startsWith('symbol-') ? 'Symbol' : 'String';
  if (row?.key_type !== keyType || typeof row?.value_type !== 'string' || row.starts !== 2 || row.identity_changed !== true || row.values_preserved !== true) errors.push('Generic replacement: ' + name + ' observation failed');
}
if (new Set([...genericity.values()].map(row => row?.value_type)).size !== 5) errors.push('Generic replacement does not cover five distinct value types');
const matrix = paper?.observation_matrix;
const expectedMatrix = requirements.map((_, row) => requirements.map((_, column) => Number(row === column || (row === 4 && column === 0))));
if (!isDeepStrictEqual(paper?.requirements, requirements) || !isDeepStrictEqual(paper?.parameters, requirements)) errors.push('FR-DP inventory is incomplete or reordered');
if (!isDeepStrictEqual(paper?.declared_coupling, [{ requirement: 'Declared consumer', parameter: 'Service value' }])) errors.push('FR-DP declared dependency differs');
if (!isDeepStrictEqual(matrix, expectedMatrix)) errors.push('FR-DP observations contain missing effects or undeclared coupling');
const replacementValues = [[4, 1, 1, '1', 8], [3, 2, 1, '1', 6], [3, 1, 2, '1', 6], [3, 1, 1, '2', 6], [3, 1, 1, '1', 9]];
const perturbations = namedRows(paper?.perturbations, requirements, 'FR-DP replacement', 'parameter');
for (const [index, parameter] of requirements.entries()) {
  const changed = expectedMatrix.map(row => Boolean(row[index]));
  const expected = { parameter, before: [3, 1, 1, '1', 6], after: replacementValues[index], changed,
    starts: changed.map(value => 1 + Number(value)), binding_identity_preserved: [index !== 0, true, index !== 0 && index !== 4] };
  if (!isDeepStrictEqual(perturbations.get(parameter), expected)) errors.push('FR-DP replacement: ' + parameter + ' observation differs');
}
const ownership = namedRows(isolation?.cases, ['logger-replacement', 'diagnostic-failure', 'isolated-replacement', 'package-project-isolation'], 'Ownership observations', 'id');
if (isolation?.source_revision !== julia?.revision || [...ownership.values()].some(row => !measured(row))) errors.push('Ownership observations failed or describe another revision');
if (kernels?.revision !== julia?.revision) errors.push('Allocation kernel revision mismatch');
if (!kernels?.kernels || !isDeepStrictEqual(Object.keys(kernels.kernels).sort(), Object.keys(kernelObservations).sort())) errors.push('Allocation kernel inventory is incomplete');
for (const [name, observation] of Object.entries(kernelObservations)) {
  const row = kernels?.kernels?.[name];
  const zero = zeroAllocationKernels.has(name);
  const policy = zero ? 'zero' : snapshotKernels.has(name) ? 'owned dependency snapshot' : 'dynamic callback or scoped view';
  if (!isDeepStrictEqual(row?.observation, observation) || !measuredTiming(row) || !nonnegativeInteger(row?.allocation_bytes) || !nonnegativeInteger(row?.allocations) ||
    row?.allocation_policy !== policy || (zero && (row.allocation_bytes !== 0 || row.allocations !== 0))) errors.push('Allocation kernel: ' + name + ' failed or is unmeasured');
}
let evidence = { independence_status: 'evidence-incomplete', universal_independence_demonstrated: false };
try {
  const verified = verifyEvidence({ substitution, review: ownershipReview, architecture: current, features: manifest.features.map(feature => feature.name), revision: julia?.revision });
  errors.push(...verified.errors);
  evidence = verified.summary;
} catch (error) {
  errors.push('Architectural evidence: ' + error.message);
}
const diagrams = [
  ['architecture.svg', 'Source ownership and dependencies', () => architectureSvg(architecture)],
  ['axioms.svg', 'Measured FR–DP responses', () => axiomaticSvg(paper)],
  ['substitution.svg', 'Feature substitution coverage', () => substitutionSvg(substitution)],
].map(([filename, title, render]) => {
  try { return [filename, render()]; }
  catch (error) {
    errors.push(title + ': incomplete diagram evidence (' + error.message + ')');
    return [filename, unavailableSvg(title)];
  }
});

const counts = {
  total: rows.length,
  matched: rows.filter(row => row.status === 'ok').length,
  zero_allocation: rows.filter(row => row.status === 'ok' && row.julia_timing.allocation_bytes === 0 && row.julia_timing.allocations === 0).length,
};
const status = counts.matched === counts.total && errors.length === 0 ? 'passed' : 'failed';
const sourceRevision = julia?.revision ?? process.env.GITHUB_SHA ?? 'unavailable';
const referenceCommit = inventory?.reference_commit ?? 'unavailable';
const generatedAt = new Date().toISOString();
const workflowUrl = process.env.GITHUB_RUN_ID && process.env.GITHUB_REPOSITORY
  ? (process.env.GITHUB_SERVER_URL ?? 'https://github.com') + '/' + process.env.GITHUB_REPOSITORY + '/actions/runs/' + process.env.GITHUB_RUN_ID : null;
const report = {
  schema_version: 4, generated_at: generatedAt, source_revision: sourceRevision, reference_commit: referenceCommit,
  reference_version: inventory?.reference_version, workflow_url: workflowUrl, status, counts, errors,
  runtimes: { julia: { ...julia, features: undefined }, cordis: { ...cordis, features: undefined } },
  features: rows, architecture: architecture && { ...architecture, after: current && { ...current, definitions: undefined } }, axioms: paper, isolation, kernels,
  substitution, ownership_review: ownershipReview, evidence,
};
await persist(resolve(resultsRoot, 'latest.json'), JSON.stringify(report, null, 2) + '\n');
for (const [filename, contents] of diagrams) await persist(resolve(resultsRoot, filename), contents);

const cell = value => String(value ?? 'unavailable').replaceAll('|', '\\|').replace(/[\r\n]+/g, ' ');
const number = value => Number.isFinite(value) ? value.toLocaleString('en-US', { maximumFractionDigits: 0 }) : '—';
const ratio = value => positive(value) ? value.toLocaleString('en-US', { maximumSignificantDigits: 3 }) + '×' : '—';
const repository = process.env.GITHUB_REPOSITORY ?? 'D3MZ/Cordis.jl';
const sourceLink = /^[a-f0-9]{40}$/.test(sourceRevision)
  ? '[' + sourceRevision.slice(0, 12) + '](https://github.com/' + repository + '/commit/' + sourceRevision + ')' : cell(sourceRevision);
const rowsText = rows.map(row => '| ' + [
  row.id, cell(row.contract), number(row.julia_timing?.median_ns), number(row.cordis_timing?.median_ns),
  ratio(row.cordis_over_julia), number(row.julia_timing?.allocation_bytes), number(row.julia_timing?.allocations), number(row.julia_timing?.samples) + ' / ' + number(row.cordis_timing?.samples), row.status,
].join(' | ') + ' |');
const coverageText = (current?.ownership_coverage ?? []).map(row => {
  const baseline = ownershipReview?.baseline?.groups?.find(group => group.feature === row.feature);
  const coverage = substitution?.coverage?.find(group => group.feature === row.feature);
  return '| ' + [cell(row.feature), number(row.owned), number(row.foreign), number(baseline?.unresolved) + ' → ' + number(row.unresolved),
    coverage?.status === 'witnessed' ? coverage.cases.map(cell).join(', ') : 'unverified'].join(' | ') + ' |';
});
const readme = [
  '# Benchmarks', '',
  'Source ' + sourceLink + ' · [upstream Cordis ' + cell(inventory?.reference_version) + '](https://github.com/cordiverse/cordis/tree/' + referenceCommit + ') · ' + counts.matched + '/' + counts.total + ' matching observations' + (workflowUrl ? ' · [run](' + workflowUrl + ')' : ''), '',
  cell(julia?.version) + ' / Node ' + cell(cordis?.version) + ' · ' + cell(julia?.machine?.cpu) + ' · one execution thread · GC enabled.', '',
  'Median ns per complete operation, including acquisition, cleanup, child-process startup, fresh-module compilation, and requested waits. Parent benchmark startup and warmup are excluded. Ratio = upstream Cordis / Cordis.jl. Allocations cover the Julia parent process; Node and child-process allocations are unavailable. Samples = Julia / Cordis; the Julia time budget extends to collect at least ' + cell(julia?.parameters?.minimum_samples) + ' observations.', '',
  '## Axiomatic checks', '',
  'Evidence validation: **' + status + '**. Architectural independence: **' + cell(evidence.independence_status) + '**. Passing checks validate the listed observations; they do not certify independence across every feature.', '',
  'The original five-parameter matrix is preserved. The extended suite exercises ' + cell(evidence.measured_parameters) + ' parameters in one composed fixture, with ' + cell(evidence.measured_fr_dp_cells) + ' before/after FR–DP comparisons and a deliberately coupled negative control. A separate equal-contract memory-to-local provider swap checks read, byte slice, write, directory listing, sibling observations, identities and cleanup. These are finite witnesses in ' + cell(evidence.witnessed_feature_families) + '/' + cell(current?.features?.length) + ' feature families.', '',
  '![Feature substitution coverage](benchmark/results/substitution.svg)', '',
  'Matrix cells: **1** = observed change; **0** = measured unchanged; **?** / JSON `null` = unverified. The raw parameter matrix retains the declared service-to-consumer effect. The feature rollup takes the maximum over participating contracts and cannot show that same-family edge; provider substitution remains a separate witness. Configuration/input changes do not substitute entire library modules. The source dependency matrix is a separate structural measurement.', '',
  '![Measured FR–DP responses](benchmark/results/axioms.svg)', '',
  '![Source ownership and dependencies](benchmark/results/architecture.svg)', '',
  'Source inspection covers ' + cell(current?.summary?.files) + ' files and ' + cell(current?.features?.length) + ' features: ' + cell(current?.summary?.field_mutations) + ' syntactic mutation candidates, ' + cell(current?.summary?.owned_field_mutations) + ' resolved as owned, ' + cell(current?.summary?.foreign_field_mutations) + ' resolved as foreign, and ' + cell(current?.summary?.unresolved_field_mutations) + ' unresolved. Constructors, stable local aliases and declared field types supply receiver evidence; unknown calls, rebinding, dynamic owners, overloaded properties and ambiguous mutator dispatch limit the analysis. Candidate counts include a reviewed `replace!` false positive and do not count every runtime mutation.', '',
  '**Reviewed coupling:** the native HTTP client path writes `HTTPResponse.config`, owned by HTTP messages. This remains a conservative static unknown and is demonstrated separately by object/config identity observations. Include source depends on `YAML.Resolver.implicit_resolvers`; the pinned dependency creates separate resolver tables. The WebSocket adapter depends on HTTP close-state fields and internal helpers; its review uses source and type reflection, not a replacement or close-handshake test. None of these dependencies is reclassified as independent to make the report pass.', '',
  '`registercommand!` now resolves its constructed `CommandSpec` before `command.handle` is assigned. The public alias registration/cleanup witness succeeds, while `alias!` retains its `CommandSpec.owner::Any` boundary as statically unresolved. Each candidate has a resolution reason and evidence trace in the [raw report](benchmark/results/latest.json).', '',
  '| Feature family | Static owned | Static foreign | Unresolved: prior → current | Direct behavioral witnesses |',
  '| --- | ---: | ---: | ---: | --- |',
  ...coverageText, '',
  'Unverified families: ' + (evidence.unverified_feature_families ?? []).map(cell).join(', ') + '. A witnessed family still has untested operations, inputs and consumers. Field-owner overrides, reviewed external representation dependencies and the original audit categories remain explicit in the raw evidence.', '',
  '## All features', '',
  '| ID | Measured operation | Cordis.jl ns | Cordis ns | Ratio | Bytes | Allocations | Samples | Status |',
  '| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |',
  ...rowsText, '',
  ...rows.filter(row => row.policy_difference).map(row => row.id + ': ' + cell(row.policy_difference.compared) + '; implementation policy differences are retained in the raw evidence.'), '',
  ...(errors.length ? ['## Failed checks', '', ...errors.map(error => '- ' + cell(error)), ''] : []),
].join('\n');
await persist(resolve(repositoryRoot, 'README.md'), readme);
console.log(counts.matched + '/' + counts.total + ' upstream comparisons; ' + status);
for (const error of errors) console.error(error);
process.exitCode = status === 'passed' ? 0 : 1;
