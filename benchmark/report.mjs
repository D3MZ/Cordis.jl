import { readFile, writeFile, rename, mkdir, appendFile } from 'node:fs/promises';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { isDeepStrictEqual } from 'node:util';
import { compareRefactor, compareComponents, compareArchitecture, compareIsolation, compactArchitecture, renderRefactor, renderComponents, renderArchitecture, renderIsolation } from './comparison-report.mjs';
import { architectureSvg } from './architecture-svg.mjs';
import { compareOptimization, renderOptimization } from './optimization-report.mjs';

const benchmarkRoot = dirname(fileURLToPath(import.meta.url));
const repositoryRoot = dirname(benchmarkRoot);
const resultsRoot = resolve(benchmarkRoot, 'results');
const generatedAt = new Date().toISOString();
const globalErrors = [];
const requiredIds = [['C', 24], ['E', 24], ['V', 14], ['L', 37], ['F', 29], ['H', 29], ['A', 12], ['P', 11]]
  .flatMap(([prefix, count]) => Array.from({ length: count }, (_, index) => prefix + String(index + 1).padStart(2, '0')));

async function readJson(filename, label) {
  try { return JSON.parse(await readFile(filename, 'utf8')); }
  catch (error) { globalErrors.push(`${label}: ${error.message}`); return null; }
}
async function persist(filename, value) {
  await mkdir(dirname(filename), { recursive: true });
  await writeFile(filename + '.tmp', value);
  await rename(filename + '.tmp', filename);
}
const inventory = await readJson(resolve(benchmarkRoot, 'features.json'), 'Feature inventory');
const julia = await readJson(process.env.CORDIS_JULIA_RESULTS ?? resolve(resultsRoot, 'julia.json'), 'Julia results');
const cordis = await readJson(process.env.CORDIS_NODE_RESULTS ?? resolve(resultsRoot, 'node.json'), 'Cordis results');
const configuration = await readJson(resolve(benchmarkRoot, 'comparisons.json'), 'Comparison pins');
const architectureManifest = await readJson(resolve(benchmarkRoot, 'architecture.json'), 'Architecture manifest');
const previous = await readJson(process.env.CORDIS_BEFORE_RESULTS ?? resolve(resultsRoot, 'before.json'), 'Before-refactor results');
const components = await readJson(process.env.CORDIS_COMPONENTS_RESULTS ?? resolve(resultsRoot, 'components.json'), 'Components results');
const architecture = await readJson(process.env.CORDIS_ARCHITECTURE_RESULTS ?? resolve(resultsRoot, 'architecture.json'), 'Architecture results');
const isolation = await readJson(process.env.CORDIS_ISOLATION_RESULTS ?? resolve(resultsRoot, 'isolation.json'), 'Ownership results');
const optimizationBefore = await readJson(resolve(resultsRoot, 'optimization-before.json'), 'Optimization baseline');
const optimizationAfter = await readJson(resolve(resultsRoot, 'optimization-after.json'), 'Optimization current');
const descriptions = new Map();
for (const feature of inventory?.features ?? []) {
  if (descriptions.has(feature.id)) globalErrors.push(`Duplicate inventory ID: ${feature.id}`);
  descriptions.set(feature.id, feature);
}
for (const id of requiredIds) if (!descriptions.has(id)) globalErrors.push(`Missing inventory ID: ${id}`);
for (const id of descriptions.keys()) if (!requiredIds.includes(id)) globalErrors.push(`Unexpected inventory ID: ${id}`);
if (descriptions.size !== 180) globalErrors.push(`Inventory contains ${descriptions.size} unique IDs; expected 180`);

const environmentErrors = [];
for (const [label, report] of [['Julia', julia], ['Cordis', cordis]]) {
  if (!report) continue;
  if (report.reference_commit !== inventory?.reference_commit) environmentErrors.push(`${label} reference revision differs from features.json`);
  if (report.machine?.threads !== 1) environmentErrors.push(`${label} did not record one execution thread`);
  if (ownsMachine(report, 'interactive_threads') && report.machine.interactive_threads !== 0) environmentErrors.push(`${label} recorded an additional interactive execution thread`);
  if (report.parameters?.evals !== 1) environmentErrors.push(`${label} did not record one evaluation per sample`);
  if (report.parameters?.gc_enabled !== true) environmentErrors.push(`${label} did not record enabled garbage collection`);
}
if (julia && cordis && julia.revision !== cordis.revision) environmentErrors.push('Julia and Cordis results have different source revisions');
if (julia && cordis && julia.machine?.cpu !== cordis.machine?.cpu) environmentErrors.push('Julia and Cordis results have different CPU descriptions');
if (cordis?.parameters?.automatic_environment_proxy !== false) environmentErrors.push('Cordis did not record disabled automatic environment proxy routing');
globalErrors.push(...environmentErrors);

function ownsMachine(report, key) { return report.machine !== null && typeof report.machine === 'object' && Object.hasOwn(report.machine, key); }

const owns = (value, key) => value !== null && typeof value === 'object' && Object.hasOwn(value, key);
const positive = value => typeof value === 'number' && Number.isFinite(value) && value > 0;
const nonnegativeInteger = value => Number.isSafeInteger(value) && value >= 0;
function compactTiming(timing) {
  const keys = ['median_ns', 'mean_ns', 'minimum_ns', 'p99_ns', 'stddev_ns', 'samples', 'evaluations_per_sample', 'allocation_bytes', 'allocations', 'gc_median_ns'];
  return Object.fromEntries(keys.filter(key => owns(timing, key)).map(key => [key, timing[key]]));
}
function runtimeMetadata(report) {
  if (!report) return null;
  const keys = ['runtime', 'version', 'cordis_version', 'tool', 'tool_version', 'revision', 'reference_commit', 'generated_at', 'machine', 'parameters'];
  return Object.fromEntries(keys.filter(key => owns(report, key)).map(key => [key, report[key]]));
}
function compareFeature(id) {
  const native = julia?.features?.[id];
  const reference = cordis?.features?.[id];
  const feature = descriptions.get(id) ?? { id, family: 'missing inventory', contract: 'Missing feature description' };
  const errors = [];
  let status = 'ok';
  const fail = (kind, message) => { if (status === 'ok') status = kind; errors.push(message); };
  for (const [label, row] of [['Julia', native], ['Cordis', reference]]) {
    if (!row) fail('missing', `${label} result is missing`);
    else if (row.status !== 'ok') fail(row.status === 'verified' ? 'unmeasured' : row.status ?? 'missing', `${label}: ${row.status ?? 'missing status'}${row.error ? ` — ${row.error}` : ''}`);
    if (row?.status === 'ok') {
      if (!owns(row, 'observation') || !owns(row, 'expected')) fail('missing_contract', `${label} is missing an observation or expected descriptor`);
      else if (!isDeepStrictEqual(row.observation, row.expected)) fail('observation_mismatch', `${label} observation differs from its expected descriptor`);
      if (!positive(row.timing?.median_ns) || !Number.isSafeInteger(row.timing?.samples) || row.timing.samples < 1 || row.timing?.evaluations_per_sample !== 1) fail('invalid_timing', `${label} is missing a finite positive median, sample count, or single-evaluation measurement`);
    }
  }
  if (native && reference) {
    if (owns(native, 'expected') && owns(reference, 'expected') && !isDeepStrictEqual(native.expected, reference.expected)) fail('expected_mismatch', 'Julia and Cordis expected descriptors differ');
    if (owns(native, 'observation') && owns(reference, 'observation') && !isDeepStrictEqual(native.observation, reference.observation)) fail('observation_mismatch', 'Julia and Cordis observations differ');
  }
  if (native?.status === 'ok' && (!nonnegativeInteger(native.timing?.allocation_bytes) || !nonnegativeInteger(native.timing?.allocations))) fail('invalid_allocations', 'Julia allocation bytes or allocation count is missing or invalid');
  if (status === 'ok' && !positive(reference.timing.median_ns / native.timing.median_ns)) fail('invalid_timing', 'The ratio is not a finite positive number');
  for (const error of environmentErrors) fail('environment_mismatch', error);
  return {
    id, family: feature.family, contract: feature.contract, status,
    julia_status: native?.status ?? 'missing', cordis_status: reference?.status ?? 'missing',
    observation: status === 'ok' ? native.observation : null,
    expected: status === 'ok' ? native.expected : null,
    julia_observation: status === 'ok' ? undefined : native?.observation,
    cordis_observation: status === 'ok' ? undefined : reference?.observation,
    julia_expected: status === 'ok' ? undefined : native?.expected,
    cordis_expected: status === 'ok' ? undefined : reference?.expected,
    julia_timing: status === 'ok' ? compactTiming(native.timing) : null,
    cordis_timing: status === 'ok' ? compactTiming(reference.timing) : null,
    cordis_over_julia: status === 'ok' ? reference.timing.median_ns / native.timing.median_ns : null,
    errors,
  };
}
const rows = requiredIds.map(compareFeature);
const refactorComparison = compareRefactor(previous, julia, inventory, configuration ?? {});
const componentsComparison = compareComponents(components, julia, configuration ?? {});
const architectureComparison = compareArchitecture(architecture, julia, configuration ?? {}, architectureManifest);
const isolationComparison = compareIsolation(isolation, julia);
const optimizationComparison = compareOptimization(optimizationBefore, optimizationAfter, previous, julia, refactorComparison, componentsComparison, configuration ?? {optimization_gate: {}});
globalErrors.push(...optimizationComparison.errors.map(error => 'Optimization: ' + error));
if (process.env.GITHUB_EVENT_NAME === 'pull_request' && process.env.GITHUB_HEAD_REF === configuration?.optimization_gate?.branch && optimizationComparison.target_status !== 'met') globalErrors.push('Symbolic-dependency performance merge gate not met');
for (const [name, comparison] of [['Refactor', refactorComparison], ['Components', componentsComparison], ['Architecture', architectureComparison], ['Ownership', isolationComparison]]) {
  globalErrors.push(...comparison.errors.map(error => name + ': ' + error));
}
await persist(resolve(resultsRoot, 'architecture.svg'), architectureComparison.renderable ? architectureSvg(architecture) : '<svg xmlns="http://www.w3.org/2000/svg" width="700" height="80"><rect width="700" height="80" fill="white"/><text x="20" y="44" font-family="sans-serif" font-size="18">Architecture inspection unavailable; see report diagnostics.</text></svg>\n');
const counts = { total: rows.length, ok: rows.filter(row => row.status === 'ok').length };
counts.unsuccessful = counts.total - counts.ok;
counts.zero_allocation = rows.filter(row => row.status === 'ok' && row.julia_timing.allocation_bytes === 0 && row.julia_timing.allocations === 0).length;
const workflowUrl = process.env.GITHUB_RUN_ID && process.env.GITHUB_REPOSITORY
  ? `${process.env.GITHUB_SERVER_URL ?? 'https://github.com'}/${process.env.GITHUB_REPOSITORY}/actions/runs/${process.env.GITHUB_RUN_ID}` : null;
const sourceRevision = julia?.revision ?? cordis?.revision ?? process.env.GITHUB_SHA ?? 'unavailable';
const families = new Map();
for (const row of rows) {
  if (!families.has(row.family)) families.set(row.family, []);
  families.get(row.family).push(row);
}
const escapeCell = value => String(value ?? 'unavailable').replace(/\|/g, '\\|').replace(/[\r\n]+/g, ' ');
const diagnosticLine = value => escapeCell(String(value).split(/[\r\n]/, 1)[0]);
const integer = value => Number(value).toLocaleString('en-US', { maximumFractionDigits: 0 });
const nanoseconds = value => Number(value).toLocaleString('en-US', { maximumFractionDigits: value < 100 ? 2 : 0 });
const ratio = value => value.toLocaleString('en-US', { maximumSignificantDigits: 4 }) + '×';
const title = value => String(value).replace(/(^|[ -])\w/g, match => match.toUpperCase());
const runtimeLine = report => report ? `${escapeCell(report.runtime)} ${escapeCell(report.version)} · ${escapeCell(report.tool)} ${escapeCell(report.tool_version)}` : 'unavailable';
const value = (report, section, key) => escapeCell(report?.[section]?.[key]);
const sourceLink = process.env.GITHUB_REPOSITORY && /^[a-f0-9]{40}$/.test(sourceRevision)
  ? `[${sourceRevision.slice(0, 12)}](${process.env.GITHUB_SERVER_URL ?? 'https://github.com'}/${process.env.GITHUB_REPOSITORY}/commit/${sourceRevision})` : `\`${escapeCell(sourceRevision)}\``;
const referenceCommit = inventory?.reference_commit ?? 'unavailable';
const referenceLink = /^[a-f0-9]{40}$/.test(referenceCommit)
  ? `[${referenceCommit.slice(0, 12)}](https://github.com/cordiverse/cordis/tree/${referenceCommit})` : escapeCell(referenceCommit);

const metadata = [
  `Generated ${generatedAt}. Source revision ${sourceLink}; reference Cordis ${escapeCell(inventory?.reference_version)} at ${referenceLink}.`,
  workflowUrl ? `[Workflow run](${workflowUrl}).` : 'Generated locally.',
  '',
  `${counts.ok}/${counts.total} feature scenarios have matching typed JSON observations, matching expected descriptors, and measurements from both runtimes. ${counts.zero_allocation} measured Julia scenarios recorded zero allocated bytes and zero allocations.`,
  '',
  '| Runtime | Toolchain | CPU | Architecture / OS | Execution threads | Requested seconds / samples |',
  '| --- | --- | --- | --- | ---: | ---: |',
  `| Julia | ${runtimeLine(julia)} | ${value(julia, 'machine', 'cpu')} | ${value(julia, 'machine', 'architecture')} / ${value(julia, 'machine', 'os')} | ${value(julia, 'machine', 'threads')} | ${value(julia, 'parameters', 'seconds')} / ${value(julia, 'parameters', 'samples')} |`,
  `| Cordis | ${runtimeLine(cordis)} | ${value(cordis, 'machine', 'cpu')} | ${value(cordis, 'machine', 'architecture')} / ${value(cordis, 'machine', 'os')} | ${value(cordis, 'machine', 'threads')} | ${value(cordis, 'parameters', 'seconds')} / ${value(cordis, 'parameters', 'samples')} |`,
  '',
  'Medians are nanoseconds per complete scenario with one evaluation per sample. Runner startup, initial warmup, and observation comparison occur outside timing; subprocess startup and runtime code generation remain part of workloads that perform them. Garbage collection stays enabled. Cordis / Julia is the reference median divided by the Julia median, so a value above 1 means Julia completed this scenario sooner. Julia bytes and allocations are BenchmarkTools estimates per evaluation in the benchmark process; child-process allocations are excluded. Node allocation counts are unavailable from Tinybench. A matching scenario establishes the recorded behavior, not exhaustive conformance of every path in its feature.',
].join('\n');
const summary = [
  '### Coverage by benchmark family', '',
  '| Family | Measured and matched | Missing, failed or unmatched | Julia zero allocation |',
  '| --- | ---: | ---: | ---: |',
  ...[...families].map(([family, members]) => {
    const measured = members.filter(row => row.status === 'ok');
    const allocationFree = measured.filter(row => row.julia_timing.allocation_bytes === 0 && row.julia_timing.allocations === 0).length;
    return `| ${escapeCell(title(family))} | ${measured.length} / ${members.length} | ${members.length - measured.length} | ${allocationFree} |`;
  }),
].join('\n');
function featureTables() {
  return [...families].map(([family, members]) => [
    `### ${title(family)}`, '',
    '| Feature | Scenario contract | Julia median ns | Cordis median ns | Cordis / Julia | Julia bytes | Julia allocations | Status |',
    '| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |',
    ...members.map(row => {
      const measurements = row.status === 'ok'
        ? [nanoseconds(row.julia_timing.median_ns), nanoseconds(row.cordis_timing.median_ns), ratio(row.cordis_over_julia), integer(row.julia_timing.allocation_bytes), integer(row.julia_timing.allocations)]
        : ['—', '—', '—', '—', '—'];
      return `| ${row.id} | ${escapeCell(row.contract)} | ${measurements.join(' | ')} | ${escapeCell(row.status)} |`;
    }),
  ].join('\n')).join('\n\n');
}
const failures = rows.filter(row => row.status !== 'ok');
const diagnostics = [
  ...(globalErrors.length ? ['### Run diagnostics', '', ...globalErrors.map(error => `- ${escapeCell(error)}`), ''] : []),
  ...(failures.length ? ['### Scenario diagnostics', '', ...failures.map(row => `- **${row.id} — ${escapeCell(row.status)}:** ${row.errors.map(diagnosticLine).join('; ')}`)] : []),
].join('\n');
const generatedBlock = [metadata, summary, renderRefactor(refactorComparison, rows), renderOptimization(optimizationComparison), renderComponents(componentsComparison), renderArchitecture(architectureComparison), renderIsolation(isolationComparison), featureTables(), diagnostics].filter(Boolean).join('\n\n');

let readmeUpdated = false;
try {
  const readmePath = resolve(repositoryRoot, 'README.md');
  const original = await readFile(readmePath, 'utf8');
  const start = '<!-- BENCHMARKS:START -->', end = '<!-- BENCHMARKS:END -->';
  if (original.split(start).length !== 2 || original.split(end).length !== 2 || original.indexOf(start) > original.indexOf(end)) throw new Error('README must contain exactly one ordered BENCHMARKS:START / BENCHMARKS:END marker pair');
  const updated = original.slice(0, original.indexOf(start) + start.length) + '\n\n' + generatedBlock + '\n\n' + original.slice(original.indexOf(end));
  await persist(readmePath, updated);
  readmeUpdated = true;
} catch (error) { globalErrors.push(`README update: ${error.message}`); }

const report = {
  schema_version: 2, generated_at: generatedAt,
  status: counts.unsuccessful === 0 && globalErrors.length === 0 ? 'passed' : 'failed',
  source_revision: sourceRevision, reference_commit: referenceCommit, reference_version: inventory?.reference_version,
  workflow_url: workflowUrl, counts, readme_updated: readmeUpdated,
  runtimes: { julia: runtimeMetadata(julia), cordis: runtimeMetadata(cordis), baseline: runtimeMetadata(previous) },
  errors: globalErrors, features: rows,
  comparisons: { refactor: refactorComparison, optimization: optimizationComparison, components: componentsComparison, isolation: isolationComparison },
  architecture: compactArchitecture(architectureComparison),
};
await persist(resolve(resultsRoot, 'latest.json'), JSON.stringify(report, null, 2) + '\n');
const readmeDiagnostic = globalErrors.filter(error => error.startsWith('README update:')).map(error => `\n\n${escapeCell(error)}`).join('');
await persist(resolve(resultsRoot, 'report.md'), '# Cordis.jl benchmark comparison\n\n' + generatedBlock.replace('(benchmark/results/architecture.svg)', '(architecture.svg)') + readmeDiagnostic + '\n');
if (process.env.GITHUB_STEP_SUMMARY) await appendFile(process.env.GITHUB_STEP_SUMMARY, '# Cordis.jl benchmarks\n\n' + metadata + '\n\n' + summary + '\n\n' + renderComponents(componentsComparison) + '\n\n' + renderIsolation(isolationComparison) + '\n');
console.log(`${counts.ok}/${counts.total} measured feature comparisons passed; report ${report.status}.`);
for (const error of globalErrors) console.error(error);
process.exitCode = report.status === 'passed' ? 0 : 1;
