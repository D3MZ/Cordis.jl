import { isDeepStrictEqual } from 'node:util';
import { readFileSync } from 'node:fs';

const fullSpecs = JSON.parse(readFileSync(new URL('./fullmatrix.json', import.meta.url), 'utf8'));

const requirementNames = ['Service value', 'Event result', 'Log exporter', 'Memory contents', 'CLI aliases', 'Timer callback', 'Environment snapshot', 'Loader entry', 'Include entry', 'Journal reduction', 'Lifecycle inverse', 'Declared consumer'];
const parameterNames = ['Service implementation', 'Event implementation', 'Exporter implementation', 'Memory mount implementation', 'Command implementation', 'Timer callback implementation', 'Environment input', 'Loader configuration', 'Include document', 'Journal changes', 'Effect inverse implementation', 'Consumer implementation'];
const familyNames = ['Context and services', 'Events', 'Logging', 'Memory provider', 'CLI', 'Timers', 'Environment', 'Loader', 'Include source', 'Configuration journal', 'Lifecycle', 'Context and services'];
const caseNames = ['service', 'events', 'logging', 'memory', 'cli', 'timers', 'environment', 'loader', 'include', 'journal', 'lifecycle', 'consumer'];
const baseline = [3, 1, 1, '1', [11, 11, 1], 1, '1', 1, 1, 1, [1, 1], 6];
const replacementValues = [4, 2, 2, '2', [12, 12, 1], 2, '2', 2, 2, 2, [2, 1], 9];
const bindingRows = [0, 4, 5, 5, 6, 7, 8, 9, 10, 11, -1];
const expectedMatrix = requirementNames.map((_, row) => parameterNames.map((_, column) => Number(row === column || (row === 11 && column === 0))));
const findingContracts = {
  'http-response-config': ['internal-cross-feature-write', { native_transport: true, response_type: 'HTTPResponse', same_response: true, original_config_empty: true, replaced_config: true, assigned_request_config: true, marker: 17 }],
  'command-construction': ['concrete-constructor-ownership', { owner_matches: true, owner_declaration: 'CLI', owner_concrete: true, action_concrete: true, parameters_concrete: true, handle_type: 'EffectHandle', handle_declared: true, handle_initialized: true, handle_owner: true, alias_registered: true, alias_removed: true, original_preserved: true, command_removed: true }],
  'command-owner-assignment': ['concrete-owner-boundary', { owner_matches: true, owner_declaration: 'CLI', owner_concrete: true, action_concrete: true, parameters_concrete: true, handle_type: 'EffectHandle', handle_declared: true, handle_initialized: true, handle_owner: true, alias_registered: true, alias_removed: true, original_preserved: true, command_removed: true }],
  'command-owner-cleanup': ['concrete-owner-boundary', { owner_matches: true, owner_declaration: 'CLI', owner_concrete: true, action_concrete: true, parameters_concrete: true, handle_type: 'EffectHandle', handle_declared: true, handle_initialized: true, handle_owner: true, alias_registered: true, alias_removed: true, original_preserved: true, command_removed: true }],
  'yaml-resolver-filter': ['external-representation-dependency', { resolver_type: 'YAML.Resolver', separate_tables: true, sibling_unchanged: true, defaults_unchanged: true, parsed_id: 'probe' }],
  'yaml-resolver-assignment': ['external-representation-dependency', { resolver_type: 'YAML.Resolver', separate_tables: true, sibling_unchanged: true, defaults_unchanged: true, parsed_id: 'probe' }],
  'websocket-writeclosed': ['external-representation-dependency', { socket_type: 'HTTP.WebSockets.WebSocket', fields_present: true, helpers_present: true }],
  'websocket-readclosed': ['external-representation-dependency', { socket_type: 'HTTP.WebSockets.WebSocket', fields_present: true, helpers_present: true }],
  'replace-operation': ['syntactic-mutation-false-positive', { selected_module: 'Cordis', selected_file: 'core.jl', dictionary_unchanged: true, replacements: 0 }],
};
const findingSources = {
  'http-response-config': ['src/network/http.jl', 'fetchresponse', 'response', ['config'], '=', 'HTTP client', 'HTTP messages'],
  'command-construction': ['src/cli.jl', 'CommandSpec', 'command', ['handle'], 'new', 'CLI', 'CLI'],
  'command-owner-assignment': ['src/cli.jl', 'alias!', 'cli', ['aliases'], '=', 'CLI', 'CLI'],
  'command-owner-cleanup': ['src/cli.jl', 'alias!', 'cli', ['aliases'], 'delete!', 'CLI', 'CLI'],
  'yaml-resolver-filter': ['src/loader_source.jl', '_yaml_document', 'resolver', ['implicit_resolvers'], 'filter!', 'Include source', 'external YAML.Resolver'],
  'yaml-resolver-assignment': ['src/loader_source.jl', '_yaml_document', 'resolver', ['implicit_resolvers'], '=', 'Include source', 'external YAML.Resolver'],
  'websocket-writeclosed': ['src/network/websocket_adapter.jl', 'writecloseframe!', 'socket', ['writeclosed'], '=', 'WebSockets', 'external HTTP.WebSockets.WebSocket'],
  'websocket-readclosed': ['src/network/websocket_adapter.jl', 'deadlineclose!', 'socket', ['readclosed'], '=', 'WebSockets', 'external HTTP.WebSockets.WebSocket'],
  'replace-operation': ['src/loader.jl', 'commitgeneration!', 'previous', ['components'], 'replace!', 'Loader', null],
};

export function verifyEvidence({ substitution, review, architecture, features, revision }) {
  const errors = [];
  const check = (condition, message) => { if (!condition) errors.push(message); };
  const equal = (actual, expected, message) => check(isDeepStrictEqual(actual, expected), message);
  const inventory = (rows, names, key, label) => {
    const entries = Array.isArray(rows) ? rows : [];
    const index = new Map(entries.map(row => [row?.[key], row]));
    check(entries.length === names.length && index.size === names.length && names.every(name => index.has(name)), label + ': incomplete or duplicate inventory');
    return index;
  };
  for (const [name, report] of [['Substitution', substitution], ['Ownership review', review]]) {
    check(report?.schema_version === 1 && report?.source_revision === revision, name + ': schema or source revision differs');
    check(Number.isSafeInteger(report?.tests?.passed) && report.tests.passed > 0 && ['failed', 'errored', 'broken'].every(key => report.tests[key] === 0), name + ': assertions did not complete');
  }
  equal(substitution?.requirements, requirementNames, 'Substitution: requirement inventory differs');
  equal(substitution?.parameters, parameterNames, 'Substitution: parameter inventory differs');
  equal(substitution?.requirement_features, familyNames, 'Substitution: requirement family mapping differs');
  equal(substitution?.parameter_features, familyNames, 'Substitution: parameter family mapping differs');
  equal(substitution?.observation_matrix, expectedMatrix, 'Substitution: observed FR-DP responses differ');
  equal(substitution?.expected_matrix, expectedMatrix, 'Substitution: expected FR-DP contract differs');
  equal(substitution?.declared_coupling, [{ requirement: 'Declared consumer', parameter: 'Service implementation' }], 'Substitution: declared consumer edge differs');
  const replacements = inventory(substitution?.perturbations, parameterNames, 'parameter', 'Substitution');
  for (const [column, parameter] of parameterNames.entries()) {
    const row = replacements.get(parameter);
    const after = structuredClone(baseline);
    after[column] = replacementValues[column];
    if (column === 0) after[11] = 8;
    const changed = expectedMatrix.map(values => Boolean(values[column]));
    const restarted = changed.map(value => value && ![7, 8, 9].includes(column));
    const starts = restarted.map(value => 1 + Number(value));
    const childStarts = [1 + Number(column === 7), 1 + Number(column === 8)];
    const expected = { before: baseline, after, changed, starts, cleanup: restarted.map(Number), child_starts: childStarts,
      child_cleanup: [Number(column === 7), Number(column === 8)], binding_identity_preserved: bindingRows.map(index => index < 0 || !restarted[index]) };
    equal(row?.expected, expected, parameter + ': expected contract differs');
    for (const [key, value] of Object.entries(expected)) equal(row?.[key], value, parameter + ': ' + key + ' differs');
    equal(row?.fiber_identity_preserved, Array(12).fill(true), parameter + ': fiber identities changed');
    equal(row?.entry_identity_preserved, [true, true], parameter + ': entry identities changed');
    equal(row?.mismatch, { unexpected: [], missing: [] }, parameter + ': unexpected or missing effects');
    equal(row?.cleanup_after_disposal, starts, parameter + ': incomplete cleanup');
    equal(row?.child_cleanup_after_disposal, childStarts, parameter + ': incomplete child cleanup');
    equal(row?.include_document, [{ id: 'item', name: 'included', config: column === 8 ? 2 : 1 }], parameter + ': include document changed unexpectedly');
    check(['active', 'environment_unchanged', 'timers_completed', 'resources_released'].every(key => row?.[key] === true), parameter + ': resource witness failed');
  }
  const providers = inventory(substitution?.provider_substitutions, ['filesystem-provider-substitution'], 'id', 'Provider substitution');
  const provider = providers.get('filesystem-provider-substitution');
  const providerExpected = { original: 'value', ranged: 'al', written: 'saved', files: ['sample', 'written'] };
  for (const key of ['before', 'after', 'expected']) equal(provider?.[key], providerExpected, 'Provider substitution: ' + key + ' differs');
  for (const key of ['siblings_before', 'siblings_after']) equal(provider?.[key], baseline, 'Provider substitution: sibling observations differ');
  equal(provider?.implementations, ['MemoryFileSystem', 'LocalFileSystem'], 'Provider substitution: implementations differ');
  equal(provider?.features, ['Filesystem', 'Memory provider', 'Local provider'], 'Provider substitution: feature mapping differs');
  equal(provider?.binding_identity_preserved, Array(11).fill(true), 'Provider substitution: binding identities changed');
  check(provider?.activations === 2 && provider?.cleanup_before_disposal === 1 && provider?.cleanup_after_disposal === 2 && provider?.filesystem_identity_preserved === true && provider?.resources_released === true, 'Provider substitution: activation or cleanup failed');
  const controls = inventory(substitution?.negative_controls, ['undeclared-cli-effect'], 'id', 'Negative control');
  const control = controls.get('undeclared-cli-effect');
  const badAfter = structuredClone(baseline);
  badAfter[0] = 4; badAfter[4] = [11, 11, 2]; badAfter[11] = 8;
  equal(control?.before, baseline, 'Negative control: baseline differs');
  equal(control?.after, badAfter, 'Negative control: injected effect differs');
  equal(control?.changed, baseline.map((_, index) => [0, 4, 11].includes(index)), 'Negative control: observed change mask differs');
  equal(control?.mismatch, { unexpected: [5], missing: [] }, 'Negative control: undeclared effect was not identified');
  check(control?.detected === true && control?.parameter === parameterNames[0], 'Negative control: detection missing');
  const coverage = inventory(substitution?.coverage, features, 'feature', 'Substitution coverage');
  for (const feature of features) {
    const columns = familyNames.flatMap((family, index) => family === feature ? [index] : []);
    const cases = columns.map(index => 'matrix:' + caseNames[index]);
    if (['Filesystem', 'Memory provider', 'Local provider'].includes(feature)) cases.push('filesystem-provider-substitution');
    const row = coverage.get(feature);
    equal(row?.cases, cases, feature + ': witness inventory differs');
    equal(row?.matrix_parameters, columns.map(index => parameterNames[index]), feature + ': parameter coverage differs');
    equal(row?.status, cases.length ? 'witnessed' : 'unverified', feature + ': evidence status differs');
  }
  equal(substitution?.feature_names, features, 'Substitution: feature matrix inventory differs');
  const featureMatrix = features.map(row => features.map(column => {
    const rows = familyNames.flatMap((feature, index) => feature === row ? [index] : []);
    const columns = familyNames.flatMap((feature, index) => feature === column ? [index] : []);
    return rows.length && columns.length ? Math.max(...rows.flatMap(rowIndex => columns.map(columnIndex => expectedMatrix[rowIndex][columnIndex]))) : null;
  }));
  equal(substitution?.feature_matrix, featureMatrix, 'Substitution: unverified pairs or measured rollup differ');
  const full = substitution?.full_matrix;
  const fullRequirements = [...requirementNames, ...fullSpecs.map(spec => spec.requirement)];
  const fullParameters = [...parameterNames, ...fullSpecs.map(spec => spec.parameter)];
  const fullFamilies = [...familyNames, ...fullSpecs.map(spec => spec.family)];
  const fullBaseline = [...baseline, ...fullSpecs.map(spec => spec.before)];
  const fullValues = [...replacementValues, ...fullSpecs.map(spec => spec.after)];
  const fullExpected = fullRequirements.map((_, row) => fullParameters.map((_, column) => Number(row === column || (row === 11 && column === 0))));
  const fullBindingRows = [...bindingRows, ...fullSpecs.map((_, index) => index + parameterNames.length)];
  const allFamilies = new Set(fullFamilies);
  check(allFamilies.size === features.length && features.every(feature => allFamilies.has(feature)) && fullSpecs.length === 19, 'Full matrix: incomplete feature inventory');
  equal(full?.requirements, fullRequirements, 'Full matrix: requirement inventory differs');
  equal(full?.parameters, fullParameters, 'Full matrix: parameter inventory differs');
  equal(full?.requirement_features, fullFamilies, 'Full matrix: requirement family mapping differs');
  equal(full?.parameter_features, fullFamilies, 'Full matrix: parameter family mapping differs');
  equal(full?.feature_names, features, 'Full matrix: feature inventory differs');
  equal(full?.observation_matrix, fullExpected, 'Full matrix: observed responses differ');
  equal(full?.expected_matrix, fullExpected, 'Full matrix: expected responses differ');
  equal(full?.declared_coupling, [{ requirement: 'Declared consumer', parameter: 'Service implementation' }], 'Full matrix: declared consumer edge differs');
  const fullReplacements = inventory(full?.perturbations, fullParameters, 'parameter', 'Full matrix');
  function verifyFullPerturbation(row, column, coupled = false) {
    const parameter = fullParameters[column];
    const after = structuredClone(fullBaseline);
    after[column] = fullValues[column];
    if (column === 0) after[11] = 8;
    if (coupled) after[4] = [11, 11, 2];
    const changed = fullExpected.map(values => Boolean(values[column]));
    const restarted = changed.map(value => value && ![7, 8, 9].includes(column));
    const starts = restarted.map(value => 1 + Number(value));
    if (coupled) changed[4] = true;
    const expected = { before: fullBaseline, after, changed, starts, cleanup: restarted.map(Number),
      binding_identity_preserved: fullBindingRows.map(index => index < 0 || !restarted[index]),
      fiber_identity_preserved: Array(fullParameters.length).fill(true), active: true, environment_unchanged: true,
      mismatch: { unexpected: coupled ? [5] : [], missing: [] }, cleanup_after_disposal: starts, resources_released: true };
    equal(row?.parameter, parameter, 'Full matrix: parameter identity differs');
    for (const [key, value] of Object.entries(expected)) equal(row?.[key], value, 'Full matrix: ' + parameter + ': ' + key + ' differs');
  }
  for (const [column, parameter] of fullParameters.entries()) verifyFullPerturbation(fullReplacements.get(parameter), column);
  check(full?.negative_control?.id === 'full-matrix-undeclared-cli-effect' && full?.negative_control?.detected === true, 'Full matrix: negative control missing');
  verifyFullPerturbation(full?.negative_control, 0, true);
  const fullFeatureMatrix = features.map(row => features.map(column => {
    const rows = fullFamilies.flatMap((feature, index) => feature === row ? [index] : []);
    const columns = fullFamilies.flatMap((feature, index) => feature === column ? [index] : []);
    return rows.length && columns.length ? Math.max(...rows.flatMap(rowIndex => columns.map(columnIndex => fullExpected[rowIndex][columnIndex]))) : null;
  }));
  equal(full?.feature_matrix, fullFeatureMatrix, 'Full matrix: feature-pair rollup differs');
  const findings = inventory(review?.findings, Object.keys(findingContracts), 'id', 'Ownership review');
  for (const [id, [classification, observation]] of Object.entries(findingContracts)) {
    const row = findings.get(id);
    equal(row?.classification, classification, id + ': classification differs');
    equal(row?.observation, observation, id + ': runtime or reflection witness differs');
    equal(row?.expected, observation, id + ': expected witness differs');
    const reflected = id.startsWith('websocket-');
    equal(row?.evidence_kind, reflected ? 'source-review-and-type-reflection' : 'runtime-witness', id + ': evidence kind differs');
    equal(row?.status, reflected ? 'source-reviewed' : 'passed', id + ': witness status differs');
    equal([row?.file, row?.definition, row?.root, row?.fields, row?.operation, row?.writer_feature, row?.owner_feature], findingSources[id], id + ': reviewed source target differs');
    if (id === 'command-construction') {
      const type = architecture?.type_ownership?.find(candidate => candidate.file === row.file && candidate.name === 'CommandSpec');
      const constructor = architecture?.definitions?.find(candidate => candidate.file === row.file && candidate.name === 'CommandSpec');
      check(type?.inner_constructor === true && type?.fields?.handle === 'EffectHandle', id + ': constructor-owned handle type is absent');
      equal([type?.fields?.parameters, type?.fields?.action, type?.fields?.owner], ['P', 'F', 'O'], id + ': concrete field parameters differ');
      equal(type?.type_parameters, ['F', 'O', 'P'], id + ': constructor type parameters differ');
      check(['new', 'EffectHandle', 'effect'].every(reference => constructor?.references?.includes(reference)), id + ': handle construction or acquisition is absent');
      check(!architecture?.field_ownership?.some(candidate => candidate.file === row.file && candidate.root === row.root && isDeepStrictEqual(candidate.fields, row.fields)), id + ': handle is assigned after construction');
    } else {
      check(architecture?.field_ownership?.some(candidate => candidate.file === row?.file && candidate.definition === row.definition && candidate.root === row.root && candidate.operation === row.operation && isDeepStrictEqual(candidate.fields, row.fields)), id + ': reviewed source candidate is absent');
    }
  }
  equal([findings.get('http-response-config')?.writer_feature, findings.get('http-response-config')?.owner_feature], ['HTTP client', 'HTTP messages'], 'Ownership review: demonstrated foreign write was reclassified');
  const baselineGroups = inventory(review?.baseline?.groups, features, 'feature', 'Baseline audit');
  check(review?.baseline?.candidate_count === 400 && review?.baseline?.unresolved_count === 248 && [...baselineGroups.values()].reduce((sum, row) => sum + row.unresolved, 0) === 248, 'Baseline audit: inventory differs');
  for (const row of baselineGroups.values()) check(Object.values(row.analysis_limits).reduce((sum, count) => sum + count, 0) === row.unresolved, row.feature + ': baseline classifications do not reconcile');
  const baselineReasons = {};
  for (const row of baselineGroups.values()) for (const [reason, count] of Object.entries(row.analysis_limits)) baselineReasons[reason] = (baselineReasons[reason] ?? 0) + count;
  equal(review?.baseline?.analysis_limit_counts, baselineReasons, 'Baseline audit: aggregate classifications differ');
  const staticCoverage = inventory(architecture?.ownership_coverage, features, 'feature', 'Static ownership coverage');
  for (const feature of features) {
    const candidates = architecture?.field_ownership?.filter(row => row.feature === feature) ?? [];
    for (const status of ['owned', 'foreign', 'unresolved']) equal(staticCoverage.get(feature)?.[status], candidates.filter(row => row.status === status).length, feature + ': static ' + status + ' count differs');
  }
  const unresolved = architecture?.field_ownership?.filter(row => row.status === 'unresolved') ?? [];
  check(unresolved.every(row => typeof row.resolution === 'string' && Array.isArray(row.evidence)), 'Static ownership: unresolved reasons or evidence missing');
  const reasons = [...new Set(unresolved.map(row => row.resolution))].sort().map(reason => ({ reason, count: unresolved.filter(row => row.resolution === reason).length }));
  equal(architecture?.unresolved_reasons, reasons, 'Static ownership: reason counts do not reconcile');
  const verified = errors.length === 0;
  return { errors, summary: {
    independence_status: verified ? 'full-family-witnesses' : 'evidence-incomplete', universal_independence_demonstrated: false,
    measured_parameters: verified ? fullParameters.length : null, participating_feature_families: verified ? allFamilies.size : null,
    witnessed_feature_families: verified ? allFamilies.size : null,
    unverified_feature_families: verified ? features.filter(feature => !allFamilies.has(feature)) : features,
    measured_fr_dp_cells: verified ? fullParameters.length * fullRequirements.length : null,
    measured_feature_pairs: verified ? fullFeatureMatrix.flat().filter(value => value !== null).length : null,
    unverified_feature_pairs: verified ? fullFeatureMatrix.flat().filter(value => value === null).length : null,
    reviewed_internal_cross_feature_writes: [...findings.values()].filter(row => row.classification === 'internal-cross-feature-write').length,
    reviewed_external_representation_candidates: [...findings.values()].filter(row => row.classification === 'external-representation-dependency').length,
    status_meaning: 'Passing checks establish complete matching evidence for the named witnesses, not universal architectural independence.',
  } };
}
