import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { compareTimings } from './statistics.mjs';

const read = path => JSON.parse(readFileSync(new URL(path, import.meta.url)));
const inventory = read('features.json');
const julia = read('results/julia.json');
const cordis = read('results/node.json');
assert.equal(julia.revision, cordis.revision);
assert.equal(julia.cpu, cordis.cpu);
assert.equal(julia.threads, 1);
assert.equal(cordis.threads, 1);
assert.equal(cordis.reference_commit, inventory.reference_commit);

const display = value => new Intl.NumberFormat('en-US', { maximumSignificantDigits: 4, useGrouping: false }).format(value);
const ms = timing => display(timing.median_ns / 1e6);
const integer = value => value.toLocaleString('en-US');
const compare = (native, upstream) => {
  assert.equal(native.samples, inventory.suite_samples);
  assert.equal(upstream.samples, inventory.suite_samples);
  const comparison = compareTimings(native, upstream, inventory.features.length + 1);
  assert.notEqual(comparison.direction, 'unverified');
  const speedup = upstream.median_ns / native.median_ns;
  const speedupLabel = comparison.direction === 'inconclusive' ? '—' : display(speedup) + '×';
  return { comparison, speedup, speedupLabel };
};
const suite = { julia: julia.suite, cordis: cordis.suite, ...compare(julia.suite, cordis.suite) };
assert.deepEqual(inventory.features.map(feature => feature.algorithm), Array.from({ length: 10 }, (_, index) => index + 1));
const rows = inventory.features.map(feature => {
  const native = julia.features[feature.id];
  const upstream = cordis.features[feature.id];
  assert.deepEqual(native.observation, feature.expected);
  assert.deepEqual(upstream.observation, feature.expected);
  return { ...feature, native, upstream, ...compare(native.timing, upstream.timing) };
});

const prefix = `# Benchmarks

**Requires Julia 1.14.0-beta2 or later in the 1.x series.** CI and the benchmark below use the exact beta2 release (\`juliaup add 1.14.0-beta2\`). Older Julia releases, including earlier 1.14 prereleases, are unsupported.

The primary measurement is the median time to run **all ten algorithms once, in order**. Each sample measures the full loop; the total is not a sum of per-algorithm medians.

| Whole suite | Cordis.jl | Native Cordis (TypeScript) | Julia speedup |
|---|---:|---:|---:|
| Median | ${ms(julia.suite)} ms | ${ms(cordis.suite)} ms | ${suite.speedupLabel} |
| Allocations (bytes) | ${integer(julia.suite.allocations)} (${integer(julia.suite.allocation_bytes)}) | — | — |

<sub>Source <a href="https://github.com/D3MZ/Cordis.jl/commit/${julia.revision}">${julia.revision.slice(0, 12)}</a> · <a href="https://github.com/cordiverse/cordis/tree/${cordis.reference_commit}">upstream Cordis ${cordis.cordis_version}</a> · ${rows.length}/${rows.length} matching observations · <a href="benchmark/results/latest.json">Raw results</a><br>
Julia ${julia.version} / Node ${cordis.version} · ${julia.cpu} · one Julia execution thread and one Node event loop, GC enabled · ${inventory.suite_samples} measured passes after ${inventory.suite_warmups} warm-up passes.</sub>

### In-loop timings

| Algorithm | Measured operation | Cordis.jl median (ms) | Native Cordis median (ms) | Julia speedup |
|---|---|---:|---:|---:|
`;
const pages = [59, 60, 61, 62, 62, 64, 66, 67, 68, 69];
const table = rows.map(row => `| [${row.id}](https://arxiv.org/pdf/2608.25512v1#page=${pages[row.algorithm - 1]}) | ${row.operation} | ${ms(row.native.timing)} | ${ms(row.upstream.timing)} | ${row.speedupLabel} |`).join('\n');
const methodology = `

Julia uses one [BenchmarkTools](https://juliaci.github.io/BenchmarkTools.jl/stable/manual/) evaluation per pass; Node uses [performance.timerify](https://nodejs.org/api/perf_hooks.html#performancetimerifyfn-options) on the full asynchronous loop. Per-algorithm rows are time splits from those passes, not independently warmed trials. Both validate all ten observations after each pass, outside the timed region. A08 calls native Cordis HMR classification using a loaded-graph fixture. A09 and A10 include temporary-file setup, import, reload and cleanup; between passes, the Node harness removes only the retired fixtures’ load and resolution cache entries and restores the HMR patches installed by those fixtures. This keeps prior temporary modules from inflating later samples. These are matched observable workflows, not claims of identical internal work. A dash indicates unavailable allocation data or an inconclusive within-run comparison (simultaneous 95% intervals). Repeat runs in alternating order to distinguish code changes from machine variability.

See [the workflow](.github/workflows/benchmarks.yml) for the pinned upstream build and reproduction commands. To compare Julia revisions on one machine, run the same suite in fresh processes in A/B and B/A order, then compare each pair with \`node benchmark/compare.mjs BASELINE.json CANDIDATE.json\`. Both pairs must show more than a 10% reduction in the whole-loop median to accept a change; slower splits are reported separately.

`;

const readme = new URL('../README.md', import.meta.url);
const marker = '## Mathematical correspondence\n';
const correspondence = readFileSync(readme, 'utf8').split(marker)[1];
assert.ok(correspondence);
writeFileSync(readme, prefix + table + methodology + marker + correspondence);
writeFileSync(new URL('results/latest.json', import.meta.url), JSON.stringify({
  julia_version: julia.version, node_version: cordis.version, source_revision: julia.revision,
  reference_commit: cordis.reference_commit, cpu: julia.cpu, suite, rows,
}, null, 2) + '\n');
