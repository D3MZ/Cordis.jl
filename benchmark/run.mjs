import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { execFileSync } from 'node:child_process';
import { cpus, tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL, fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { Context } from './.reference/cordis/packages/core/lib/index.js';
import { Loader } from './.reference/cordis/packages/loader/lib/index.js';
import Hmr from './.reference/cordis/packages/hmr/lib/index.js';
import Fs from './.reference/cordis/packages/fs/core/lib/index.js';
import NodeFs from './.reference/cordis/packages/fs/node/lib/index.js';

const inventory = JSON.parse(readFileSync(new URL('features.json', import.meta.url)));
const referenceRoot = new URL('.reference/cordis/', import.meta.url);
const requireReference = createRequire(new URL('package.json', referenceRoot));
const isolateSource = new URL('packages/loader/src/config/isolate.ts', referenceRoot);
const isolateBuild = new URL('packages/loader/lib/config/isolate.js', referenceRoot);
await requireReference('esbuild').build({ entryPoints: [fileURLToPath(isolateSource)], outfile: fileURLToPath(isolateBuild), bundle: true, platform: 'node', format: 'esm', target: 'node24', packages: 'external', logLevel: 'silent' });
const { patchIsolate, accessGlobal } = await import(isolateBuild.href);
const referenceCommit = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: referenceRoot, encoding: 'utf8' }).trim();
assert.equal(referenceCommit, inventory.reference_commit);
const version = JSON.parse(readFileSync(new URL('packages/core/package.json', referenceRoot))).version;
const component = (inject, apply) => ({ inject, apply });
const running = fiber => Number(fiber.state === 2);
const withContext = callback => async () => {
  const context = new Context();
  try { return await callback(context); }
  finally { await context.fiber.dispose(); }
};

const tracking = withContext(async context => {
  const events = [];
  const fiber = await context.use(() => {});
  const dispose = fiber.ctx.effect(function* () {
    events.push(1);
    yield () => { events.push(-1); };
    events.push(2);
    return () => { events.push(-2); };
  });
  await dispose();
  await dispose();
  await fiber.dispose();
  return events;
});

const coeffects = withContext(async context => {
  const fiber = await context.use(context => { context.provide('value', 7); });
  const value = context.get('value');
  await fiber.dispose();
  return [value, Number(context.get('value') === undefined)];
});

const notification = withContext(async context => {
  const events = [], states = [];
  const left = context.isolate('value', Symbol('left'));
  const right = context.isolate('value', Symbol('right'));
  const consumer = await left.use(component(['value'], () => { events.push(1); return () => { events.push(-1); }; }));
  const other = await right.use(component(['value'], () => {}));
  states.push(running(consumer), running(other));
  const provider = await left.use(context => { context.provide('value', 1); });
  await consumer.await();
  states.push(running(consumer), running(other));
  await provider.dispose();
  await consumer.await();
  states.push(running(consumer), running(other));
  await consumer.dispose();
  await other.dispose();
  return [...states, ...events];
});

const instantiation = withContext(async context => {
  const events = [];
  let child;
  const parent = await context.use(context => {
    child = context.use(() => { events.push(1); return () => { events.push(-1); }; });
  });
  await child;
  const started = running(child);
  await parent.dispose();
  return [started, ...events];
});

const lifecycle = withContext(async context => {
  const events = [];
  const provider = context => { events.push(1); context.provide('value', 1); return () => { events.push(-1); }; };
  const first = await context.use(provider);
  const consumer = await context.use(component(['value'], context => { events.push(2); return () => { events.push(-2 * context.value); }; }));
  await first.dispose();
  await consumer.await();
  const following = await context.use(provider);
  await consumer.await();
  await following.dispose();
  await consumer.await();
  await consumer.dispose();
  return events;
});

const access = withContext(async context => {
  const events = [];
  const provider = await context.use(context => { context.provide('value', 4); });
  let child;
  const parent = await context.use(component(['value'], context => {
    events.push(context.value);
    child = context.use(context => { events.push(context.value); });
  }));
  await child;
  await parent.dispose();
  await provider.dispose();
  return events;
});

const migration = withContext(async context => {
  const oldRealm = Symbol('old'), newRealm = accessGlobal('value', 'new');
  const entry = context.isolate('value', oldRealm);
  await entry.use(context => { context.provide('value', 1); });
  const inside = await entry.use(component(['value'], () => {}));
  const outside = await context.isolate('value', oldRealm).use(component(['value'], () => {}));
  const following = await context.isolate('value', newRealm).use(component(['value'], () => {}));
  const binding = entry.reflect._getImpl('value');
  await patchIsolate({ ctx: entry, parent: { ctx: context }, options: { id: 'provider', isolate: { value: 'new' } } }, async () => {});
  await Promise.all([inside.await(), outside.await(), following.await()]);
  return [entry.get('value'), running(inside), running(outside), running(following), Number(entry.reflect._getImpl('value') === binding)];
});

async function classification() {
  const imports = new Map([['changed', ['dependent', 'leaf']], ['dependent', ['changed']], ['leaf', ['external']], ['external', []]]);
  const fixture = { _modules: { urls: () => imports.keys(), edges: async url => new Set(imports.get(url)) }, hostModules: new Set(['external']) };
  const { accepted, declined } = await Hmr.prototype._analyze.call(fixture, new Set(['changed']));
  return [accepted.size, declined.size, Number(accepted.has('changed')), Number(accepted.has('dependent')), Number(declined.has('leaf')), Number(declined.has('external'))];
}

const withLoader = callback => withContext(async context => {
  const directory = await mkdtemp(join(tmpdir(), 'cordis-algorithm-'));
  try {
    await context.use(Fs, { baseUrl: pathToFileURL(directory + '/').href });
    await context.use(NodeFs);
    await context.use(Loader);
    return await callback(context, directory);
  } finally {
    await context.fiber.dispose();
    await rm(directory, { recursive: true, force: true });
  }
});
const addEntry = async (context, id, path) => {
  await context.loader.create({ id, name: pathToFileURL(path).href });
  await context.loader.await();
};
const startHmr = async context => {
  await context.use(Hmr, { watch: { enabled: false, files: [], debounce: 0 } });
  return context.std.hmr;
};

const staleselection = withLoader(async (context, directory) => {
  const dependency = join(directory, 'dependency.mjs'), entry = join(directory, 'entry.mjs'), other = join(directory, 'other.mjs');
  await writeFile(dependency, 'export const value = 1;');
  await writeFile(entry, 'import { value } from "./dependency.mjs"; export default ctx => { ctx.provide("value", value); };');
  await writeFile(other, 'export default ctx => { ctx.provide("other", 9); };');
  await addEntry(context, 'entry', entry);
  await addEntry(context, 'other', other);
  const hmr = await startHmr(context);
  const before = [context.get('value'), context.get('other')];
  const unchanged = context.loader.resolve('other').innerFiber.runtime.callback;
  await writeFile(dependency, 'export const value = 2;');
  const result = await hmr.reconcile(() => [dependency]);
  return [...before, result.settled.length, context.get('value'), context.get('other'), Number(context.loader.resolve('other').innerFiber.runtime.callback === unchanged)];
});

const transaction = withLoader(async (context, directory) => {
  const entry = join(directory, 'entry.mjs');
  const source = value => 'export default ctx => { ctx.provide("value", ' + value + '); };';
  await writeFile(entry, source(1));
  await addEntry(context, 'entry', entry);
  const hmr = await startHmr(context);
  const before = context.get('value');
  await writeFile(entry, source(2));
  const result = await hmr.reconcile(() => [entry]);
  assert.equal(result.settled.length, 1);
  const after = context.get('value');
  const fiber = context.loader.resolve('entry').innerFiber;
  const committed = fiber.runtime.callback;
  await writeFile(entry, 'throw new Error("failed import");');
  const failure = await hmr.reconcile(() => [entry]);
  const retained = context.loader.resolve('entry').innerFiber;
  return [before, after, failure.aborted.length, context.get('value'), Number(retained === fiber && retained.runtime.callback === committed)];
});

const median = values => {
  const ordered = [...values].sort((left, right) => left - right);
  const middle = Math.floor(ordered.length / 2);
  return (ordered[middle - 1] + ordered[middle]) / 2;
};
const rows = {};
const callbacks = [tracking, coeffects, notification, instantiation, lifecycle, access, migration, classification, staleselection, transaction];
for (const [index, callback] of callbacks.entries()) {
  const feature = inventory.features[index];
  const samples = feature.samples;
  const observation = await callback();
  assert.deepEqual(observation, feature.expected, feature.id);
  for (let iteration = 0; iteration < (samples === 1000 ? 1000 : 4); iteration++) assert.deepEqual(await callback(), feature.expected, feature.id);
  const raw_ns = [];
  for (let iteration = 0; iteration < samples; iteration++) {
    const start = process.hrtime.bigint();
    const actual = await callback();
    raw_ns.push(Number(process.hrtime.bigint() - start));
    assert.deepEqual(actual, feature.expected, feature.id);
  }
  rows[feature.id] = { observation, timing: { median_ns: median(raw_ns), raw_ns, samples, target_samples: samples } };
  console.log(feature.id, rows[feature.id].timing.median_ns);
}
const report = { revision: execFileSync('git', ['rev-parse', 'HEAD'], { encoding: 'utf8' }).trim(), version: process.version, cordis_version: version, reference_commit: referenceCommit, cpu: cpus()[0].model, threads: 1, features: rows };
mkdirSync(new URL('results/', import.meta.url), { recursive: true });
writeFileSync(new URL('results/node.json', import.meta.url), JSON.stringify(report));
