import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { verifyEvidence } from './evidence.mjs';

const read = async name => JSON.parse(await readFile(new URL(name, import.meta.url), 'utf8'));
const [substitution, review, architecture, manifest] = await Promise.all([
  read('./results/substitution.json'), read('./results/ownership-review.json'), read('./results/architecture.json'), read('./architecture.json'),
]);
const fixture = { substitution, review, architecture: architecture.after, features: manifest.features.map(row => row.name), revision: substitution.source_revision };
assert.deepEqual(verifyEvidence(fixture).errors, []);
const corruptions = [
  ['missing full matrix', fixture => delete fixture.substitution.full_matrix],
  ['missing full-matrix feature', fixture => fixture.substitution.full_matrix.parameter_features.pop()],
  ['invented full-matrix cell', fixture => fixture.substitution.full_matrix.feature_matrix[0][1] = 1],
  ['missing full-matrix perturbation', fixture => fixture.substitution.full_matrix.perturbations.pop()],
  ['missing full-matrix negative control', fixture => delete fixture.substitution.full_matrix.negative_control],
  ['incomplete full-matrix cleanup', fixture => fixture.substitution.full_matrix.perturbations[12].cleanup_after_disposal[12] = 0],
  ['missing observations', fixture => delete fixture.substitution.observation_matrix],
  ['unknown cells filled as zero', fixture => fixture.substitution.feature_matrix[0][0] = 0],
  ['missing intended effect', fixture => fixture.substitution.observation_matrix[0][0] = 0],
  ['hidden consumer edge', fixture => fixture.substitution.declared_coupling = []],
  ['self-fulfilling expected value', fixture => {
    fixture.substitution.perturbations[0].after[0] = 99;
    fixture.substitution.perturbations[0].expected.after[0] = 99;
  }],
  ['same provider substituted', fixture => fixture.substitution.provider_substitutions[0].implementations[1] = 'MemoryFileSystem'],
  ['missing cleanup', fixture => fixture.substitution.perturbations[0].cleanup_after_disposal[0] = 0],
  ['missing negative control', fixture => fixture.substitution.negative_controls = []],
  ['inflated family coverage', fixture => fixture.substitution.coverage[0].status = 'witnessed'],
  ['omitted foreign finding', fixture => fixture.review.findings.shift()],
  ['reassigned foreign owner', fixture => fixture.review.findings[0].owner_feature = 'HTTP client'],
  ['missing candidate', fixture => fixture.architecture.field_ownership = fixture.architecture.field_ownership.filter(row => row.definition !== 'fetchresponse')],
  ['stale review', fixture => fixture.review.source_revision = 'stale'],
  ['missing resolution reason', fixture => delete fixture.architecture.field_ownership.find(row => row.status === 'unresolved').resolution],
  ['invented reason histogram', fixture => fixture.architecture.unresolved_reasons.forEach(row => row.reason = 'invented')],
  ['hidden unknowns in feature table', fixture => fixture.architecture.ownership_coverage.forEach(row => row.unresolved = 0)],
  ['mislocated reviewed finding', fixture => {
    const source = fixture.review.findings.find(row => row.id === 'command-construction');
    for (const key of ['file', 'definition', 'root', 'fields', 'operation']) fixture.review.findings[0][key] = source[key];
  }],
  ['erased command owner type', fixture => fixture.architecture.type_ownership.find(row => row.name === 'CommandSpec').fields.owner = 'Any'],
  ['erased command handle type', fixture => fixture.architecture.type_ownership.find(row => row.name === 'CommandSpec').fields.handle = 'Any'],
  ['missing command inner constructor', fixture => fixture.architecture.type_ownership.find(row => row.name === 'CommandSpec').inner_constructor = false],
  ['missing command handle construction', fixture => {
    const constructor = fixture.architecture.definitions.find(row => row.name === 'CommandSpec');
    constructor.references = constructor.references.filter(name => name !== 'EffectHandle');
  }],
  ['uninitialized command handle', fixture => {
    const finding = fixture.review.findings.find(row => row.id === 'command-construction');
    finding.observation.handle_initialized = false;
    finding.expected.handle_initialized = false;
  }],
  ['command handle assigned later', fixture => fixture.architecture.field_ownership.push({ file: 'src/cli.jl', definition: 'CommandSpec', root: 'command', fields: ['handle'], operation: '=' })],
  ['invented baseline categories', fixture => fixture.review.baseline.analysis_limit_counts.untyped_argument = 0],
  ['failed assertions', fixture => fixture.substitution.tests.failed = 1],
];
for (const [name, corrupt] of corruptions) {
  const changed = structuredClone(fixture);
  corrupt(changed);
  const result = verifyEvidence(changed);
  assert.ok(result.errors.length > 0, name + ' must fail validation');
  assert.equal(result.summary.independence_status, 'evidence-incomplete');
  assert.equal(result.summary.measured_fr_dp_cells, null);
}
console.log('Evidence validation: valid reports accepted; ' + corruptions.length + ' misleading or incomplete reports rejected');
