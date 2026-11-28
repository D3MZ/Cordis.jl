import { reference, referenceRoot, Context, Service } from './reference.mjs';
import { mkdtemp, writeFile, readFile, rm, mkdir, readdir, stat, lstat, chmod, symlink, readlink } from 'node:fs/promises';
import { existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { createServer } from 'node:http';

const { Loader } = await reference('loader');
const { default: Group } = await reference('group');
const { default: Include } = await reference('include');
const { default: Hmr } = await reference('hmr');
const { default: Fs } = await reference('fs');
const { default: NodeFs } = await reference('fs-node');
const { default: Cli, Input } = await reference('cli');
const { default: PackageManager } = await reference('package-manager');
const journalModule = await reference('include/journal');
const { applyPatches, routeJournal } = await reference('include/patch');

async function loaderFixture(callback, { modules, importer } = {}) {
  const ctx = new Context();
  const loader = new Loader(ctx);
  const table = modules ?? { plugin: (ctx, config) => {}, other: (ctx, config) => {} };
  const previous = loader.import.bind(loader);
  loader.import = importer ?? (async name => name === 'group' ? { default: Group } : name === 'include' ? { default: Include } : { default: table[name] });
  try { return await callback(loader, ctx, previous); }
  finally { await ctx.fiber.dispose(); }
}
const active = entry => entry.innerFiber?.state === 2;
async function filesystem(ctx, directory) {
  await ctx.use(Fs, { baseUrl: pathToFileURL(directory + '/').href });
  await ctx.use(NodeFs);
}
async function includeFixture(callback, { initial = [{ id: 'a', name: 'plugin', disabled: true, config: { value: 1 } }], extension = '.json', patches = [], files = {} } = {}) {
  const directory = await mkdtemp(join(tmpdir(), 'cordis-include-'));
  const path = join(directory, 'config' + extension);
  // JSON is a YAML subset, accepted by both actual include readers.
  await writeFile(path, JSON.stringify(initial));
  for (const [name, data] of Object.entries(files)) await writeFile(join(directory, name), JSON.stringify(data));
  const ctx = new Context();
  try {
    await filesystem(ctx, directory);
    await ctx.use(Loader);
    ctx.loader.import = async name => ({ default: name === 'include' ? Include : name === 'group' ? Group : (ctx, config) => {} });
    const tree = new Include(ctx, { path: pathToFileURL(path).href, patches });
    tree.import = ctx.loader.import;
    const iterator = tree[Service.init]();
    for await (const dispose of iterator) { if (typeof dispose === 'function') ctx.effect(() => dispose); }
    await tree.await();
    return await callback(tree, ctx, path, directory);
  } finally {
    await ctx.fiber.dispose();
    await rm(directory, { recursive: true, force: true });
  }
}
async function nestedIncludeFixture(callback) {
  const initial = [{ id: 'nested', name: 'include', config: { path: 'child.json', patches: [{ id: 'a', config: { value: 2 } }] } }];
  const files = { 'child.json': [{ id: 'a', name: 'plugin', disabled: true, config: { value: 1 } }] };
  return includeFixture(async (source, ctx, path) => {
    const nested = source.resolve('nested');
    return callback(source, nested.subtree, nested, path);
  }, { initial, files });
}
async function componentFile(path, version, { failure = false, key = 'value', dependency } = {}) {
  const prefix = dependency ? `import { dependencyValue } from ${JSON.stringify('./' + dependency)};\n` : '';
  const value = dependency ? 'dependencyValue' : String(version);
  const body = failure ? 'throw new Error("activation failed")' : `ctx.provide(${JSON.stringify(key)}, ${value} + (config?.offset ?? 0));`;
  await writeFile(path, `${prefix}export default (ctx, config) => { ${body} };\n`);
}
async function hmrFixture(callback, { config } = {}) {
  const directory = await mkdtemp(join(tmpdir(), 'cordis-hmr-'));
  const path = join(directory, 'plugin.mjs');
  await componentFile(path, 1);
  const ctx = new Context();
  try {
    await filesystem(ctx, directory);
    await ctx.use(Loader);
    await ctx.loader.create({ id: 'a', name: pathToFileURL(path).href, config });
    await ctx.loader.await();
    await ctx.use(Hmr, { watch: { enabled: false, files: [], debounce: 0 } });
    return await callback(ctx.loader, ctx, ctx.std.hmr, path, directory);
  } finally {
    await ctx.fiber.dispose();
    await rm(directory, { recursive: true, force: true });
  }
}
async function childProcess(filename, args, options = {}) {
  const child = spawn(filename, args, { ...options, stdio: ['ignore', 'pipe', 'pipe'] });
  let output = '';
  child.stdout.on('data', chunk => output += chunk);
  child.stderr.on('data', chunk => output += chunk);
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => { child.kill('SIGKILL'); reject(new Error('benchmark child deadline exceeded')); }, 20000);
    child.once('error', error => { clearTimeout(timer); reject(error); });
    child.once('close', (code, signal) => { clearTimeout(timer); resolve({ code, signal, output }); });
  });
}

export function registerLoader(cases) {
  cases.set('L01', { run: () => loaderFixture(async loader => {
    await loader.create({ id: 'first', name: 'plugin', config: { scale: 2 }, inject: ['foo'], disabled: true, isolate: { foo: true }, intercept: { foo: { mode: 1 } } });
    await loader.await(); const stored = loader.resolve('first').options;
    return [stored.id, stored.name, stored.config.scale, !!stored.group, stored.inject.length, stored.disabled, Object.keys(stored.isolate).length, Object.keys(stored.intercept).length];
  }), expected: ['first', 'plugin', 2, false, 1, true, 1, 1] });
  cases.set('L02', { run: async () => {
    let imports = 0; const component = (ctx, config) => {};
    // The real namespace-import cache belongs to the host module loader.
    return loaderFixture(async (loader, ctx, original) => {
      const directory = await mkdtemp(join(tmpdir(), 'cordis-import-'));
      try {
        const path = join(directory, 'cached.mjs'); await writeFile(path, 'export default (ctx, config) => {};');
        const namespaces = new Set();
        loader.import = async name => { const value = await original(name); namespaces.add(value); return value; };
        await loader.root.update([{ id: 'a', name: pathToFileURL(path).href }, { id: 'b', name: pathToFileURL(path).href }]);
        await loader.await();
        return [namespaces.size, loader.resolve('a').innerFiber.runtime.callback === loader.resolve('b').innerFiber.runtime.callback];
      } finally { await rm(directory, { recursive: true, force: true }); }
    });
  }, expected: [1, true] });
  cases.set('L03', { run: async () => {
    let running = 0, maximum = 0;
    return loaderFixture(async loader => {
      await loader.root.update(['a', 'b', 'c'].map(name => ({ id: name, name })));
      await loader.await(); return [maximum, [...loader.entries()].filter(active).length];
    }, { importer: async name => { running++; maximum = Math.max(maximum, running); await Promise.resolve(); running--; return { default: (ctx, config) => {} }; } });
  }, expected: [3, 3] });
  cases.set('L04', { run: async () => {
    let observed = 0; const expression = { __jsExpr: '2 + 3' };
    return loaderFixture(async loader => {
      await loader.create({ id: 'a', name: 'plugin', config: { nested: [expression] } }); await loader.await();
      return [observed, loader.resolve('a').options.config.nested[0] === expression];
    }, { modules: { plugin: (ctx, config) => { observed = config.nested[0]; } } });
  }, expected: [5, true] });
  cases.set('L05', { run: () => loaderFixture(async loader => {
    await loader.root.update([{ id: 'a', name: 'plugin' }, { id: 'b', name: 'plugin' }]); await loader.await();
    const survivor = loader.resolve('b').innerFiber;
    await loader.root.update([{ id: 'b', name: 'plugin' }, { id: 'c', name: 'plugin' }]); await loader.await();
    return [Object.keys(loader.store).sort(), loader.resolve('b').innerFiber === survivor];
  }), expected: [['b', 'c'], true] });
  cases.set('L06', { run: () => loaderFixture(async loader => {
    await loader.create({ id: 'a', name: 'plugin', config: 1 }); await loader.await(); const original = loader.resolve('a').innerFiber;
    await loader.update('a', { config: 2 }); await loader.await(); const retained = loader.resolve('a').innerFiber === original;
    await loader.resolve('a').update({ name: 'other' }); await loader.await(); return [retained, loader.resolve('a').innerFiber !== original];
  }, { modules: { plugin: (ctx, config) => { ctx.on('internal/update', config => {}); }, other: (ctx, config) => {} } }), expected: [true, true] });
  cases.set('L07', { run: () => loaderFixture(async loader => {
    await loader.create({ id: 'a', name: 'plugin', disabled: true }); await loader.await(); const pending = !loader.resolve('a').innerFiber;
    await loader.update('a', { disabled: false }); await loader.await(); const first = loader.resolve('a').innerFiber;
    await loader.update('a', { disabled: true }); await loader.await(); await loader.update('a', { disabled: false }); await loader.await();
    return [pending, active(loader.resolve('a')), loader.resolve('a').innerFiber !== first];
  }), expected: [true, true, true] });
  cases.set('L08', { run: () => loaderFixture(async loader => {
    await loader.create({ id: 'g', name: 'group', group: true, config: [{ id: 'a', name: 'plugin' }, { id: 'b', name: 'plugin' }] }); await loader.await();
    return [[...loader.entries()].map(entry => entry.options.id), loader.resolve('g').subgroup.data.map(entry => entry.id)];
  }), expected: [['g', 'a', 'b'], ['a', 'b']] });
  cases.set('L09', { run: () => loaderFixture(async loader => {
    await loader.root.update([{ id: 'a', name: 'plugin', isolate: { foo: true } }, { id: 'b', name: 'plugin', isolate: { foo: 'shared' } }, { id: 'c', name: 'plugin', isolate: { foo: 'shared' } }]); await loader.await();
    const realm = loader.resolve('a').ctx[Context.isolate].foo;
    await loader.update('a', { config: 2 }); await loader.await();
    return [loader.resolve('a').ctx[Context.isolate].foo === realm, loader.resolve('b').ctx[Context.isolate].foo === loader.resolve('c').ctx[Context.isolate].foo];
  }), expected: [true, true] });
  cases.set('L10', { run: () => loaderFixture(async loader => {
    await loader.create({ id: 'a', name: 'plugin', isolate: { foo: true } }); await loader.await();
    const item = loader.resolve('a'), binding = [...item.innerFiber.provisions][0], old = binding.isolate;
    await loader.update('a', { isolate: { foo: 'new' } }); await loader.await(); return [binding.isolate !== old, item.innerFiber.ctx.get('foo')];
  }, { modules: { plugin: (ctx, config) => { ctx.provide('foo', 7); } } }), expected: [true, 7] });
  cases.set('L11', { run: () => loaderFixture(async (loader, ctx) => {
    ctx.provide('foo', 9); await loader.create({ id: 'a', name: 'plugin', isolate: { foo: true } }); await loader.await();
    const item = loader.resolve('a'), binding = [...item.innerFiber.provisions][0], old = binding.isolate;
    await loader.update('a', { isolate: {} }); await loader.await(); return [binding.isolate === old, ctx.get('foo')];
  }, { modules: { plugin: (ctx, config) => { ctx.provide('foo', 7); } } }), expected: [true, 9] });
  cases.set('L12', { run: () => loaderFixture(async loader => {
    await loader.create({ id: 'a', name: 'plugin', config: { value: 1 } }); await loader.await();
    await loader.resolve('a').innerFiber.update({ value: 3 }); return loader.resolve('a').options.config.value;
  }), expected: 3 });
  cases.set('L13', { run: async () => {
    const counts = []; for (const extension of ['.json', '.yaml']) counts.push(await includeFixture(async source => [...source.entries()].length, { extension })); return counts;
  }, expected: [1, 1] });
  cases.set('L14', { run: () => includeFixture(async (source, ctx, path) => {
    await source.update('a', { config: { value: 2 } });
    const fresh = JSON.parse(await readFile(path, 'utf8')); fresh[0].config.value = 3; await writeFile(path, JSON.stringify(fresh));
    await source.refresh(); await source.await(); await source.flush();
    return [source.resolve('a').options.config.value, JSON.parse(await readFile(path, 'utf8'))[0].config.value];
  }), expected: [3, 3] });
  cases.set('L15', { run: () => includeFixture(async (source, ctx, path, directory) => {
    await source.update('a', { config: { value: 2 } }); await source.flush();
    return [JSON.parse(await readFile(path, 'utf8'))[0].config.value, source.journal.size === 0, (await readdir(directory)).length];
  }), expected: [2, true, 1] });
  cases.set('L16', { run: () => hmrFixture(async (loader, ctx, hmr, path) => {
    hmr.hostModules.add(pathToFileURL(path).href); await componentFile(path, 2);
    const result = await hmr.reconcile(() => [path]); return [result.skipped.length, result.settled.length === 0, ctx.get('value')];
  }), expected: [1, true, 1] });
  cases.set('L17', { run: () => hmrFixture(async (loader, ctx, hmr, path) => {
    const order = [];
    const first = hmr.reconcile(async () => { order.push(1); await Promise.resolve(); await componentFile(path, 2); return [path]; });
    const second = hmr.reconcile(async () => { order.push(2); await componentFile(path, 3); return [path]; });
    await Promise.all([first, second]); return [order, ctx.get('value')];
  }), expected: [[1, 2], 3] });
  cases.set('L18', { run: () => hmrFixture(async (loader, ctx, hmr, path) => {
    const original = loader.resolve('a').innerFiber.runtime.callback; await writeFile(path, 'throw new Error("preparation failed");');
    const result = await hmr.reconcile(() => [path]); return [result.aborted.length, loader.resolve('a').innerFiber.runtime.callback === original, ctx.get('value')];
  }), expected: [1, true, 1] });
  cases.set('L19', { run: () => hmrFixture(async (loader, ctx, hmr, path) => {
    await componentFile(path, 2, { failure: true }); const result = await hmr.reconcile(() => [path]);
    return [result.aborted.length === 0, loader.resolve('a').innerFiber.state === 3];
  }), expected: [true, true] });
  cases.set('L20', { run: () => hmrFixture(async (loader, ctx, hmr, path) => {
    await componentFile(path, 2); const result = await hmr.reconcile(() => [path]);
    return [result.settled.length, result.settled.every(fiber => !fiber.inertia), ctx.get('value')];
  }), expected: [1, true, 2] });
  cases.set('L21', { run: () => hmrFixture(async (loader, ctx, hmr, path) => {
    const previous = loader.resolve('a').innerFiber.runtime.callback; await componentFile(path, 2); await hmr.reconcile(() => [path]);
    const other = new Context(); try { await other.use(previous); return [ctx.get('value'), other.get('value')]; } finally { await other.fiber.dispose(); }
  }), expected: [2, 1] });
  cases.set('L22', { run: () => loaderFixture(async loader => {
    await loader.root.update([{ id: 'g', name: 'group', group: true, config: [] }, { id: 'a', name: 'plugin' }]); await loader.await(); const original = loader.resolve('a');
    await loader.create({ id: 'b', name: 'plugin' }, null, 0); await loader.update('a', {}, 'g'); await loader.await();
    return [loader.root.data.map(item => item.id), loader.resolve('g').subgroup.data.map(item => item.id), loader.resolve('a') === original];
  }), expected: [['b', 'g'], ['a'], true] });
  cases.set('L23', { run: async () => {
    let observed = 0;
    return loaderFixture(async (loader, ctx) => {
      ctx.provide('outer', 3); ctx.provide('inner', 4);
      await loader.root.update([{ id: 'a', name: 'plugin', inject: ['outer'], config: { __jsExpr: 'ctx.outer' } }, { id: 'g', name: 'group', group: true, disabled: true, config: [{ id: 'child', name: 'plugin' }] }]);
      await loader.await(); return [observed, active(loader.resolve('g')), !active(loader.resolve('child'))];
    }, { modules: { plugin: { inject: ['inner'], apply: (ctx, config) => { observed = config; } } } });
  }, expected: [3, true, true] });
  cases.set('L24', { run: async () => {
    let release; const gate = new Promise(resolve => release = resolve);
    return loaderFixture(async loader => {
      const first = loader.create({ id: 'a', name: 'slow' }); await Promise.resolve();
      const second = loader.resolve('a').update({ name: 'fast' }); release(); await Promise.all([first, second]); await loader.await();
      return [loader.resolve('a').options.name, active(loader.resolve('a')), [...loader.entries()].length];
    }, { importer: async name => { if (name === 'slow') await gate; return { default: (ctx, config) => {} }; } });
  }, expected: ['fast', true, 1] });
  cases.set('L25', { run: async () => {
    const ctx = new Context();
    try {
      await ctx.use(Loader); const loader = ctx.loader;
      loader.import = async () => ({ default: (ctx, config) => {} });
      await loader.create({ id: 'a', name: 'plugin' }); await loader.await();
      await loader.resolve('a').innerFiber.dispose(); return loader.resolve('a').options.disabled;
    } finally { await ctx.fiber.dispose(); }
  }, expected: true });
  cases.set('L26', { run: () => loaderFixture(async loader => {
    await loader.root.update([{ id: 'g', name: 'group', group: true, config: [] }, { id: 'a', name: 'plugin' }]); await loader.await();
    const original = loader.resolve('a').innerFiber; await loader.update('a', {}, 'g'); await loader.await(); const retained = loader.resolve('a').innerFiber === original;
    await loader.update('g', { disabled: true }); await loader.await(); return [retained, !active(loader.resolve('a'))];
  }), expected: [true, true] });
  cases.set('L27', { run: () => loaderFixture(async loader => {
    await loader.create({ id: 'a', name: 'plugin' }); await loader.await(); const fiber = loader.resolve('a').innerFiber;
    return [fiber.state === 0, !fiber.inertia];
  }, { modules: { plugin: { inject: ['absent'], apply: (ctx, config) => {} } } }), expected: [true, true] });
  cases.set('L28', { run: () => includeFixture(async (source, ctx, path) => {
    const id = source.root.data[0].id, original = await readFile(path, 'utf8'); await source.refresh(); await source.await();
    const stable = source.root.data[0].id === id; await writeFile(path, '[invalid'); await source.refresh(); await source.await();
    return [stable, !!source.store[id], !original.includes(id), source.cache.content === original];
  }, { initial: [{ name: 'plugin', disabled: true }] }), expected: [true, true, true, true] });
  cases.set('L29', { run: () => {
    const base = [{ id: 'g', name: 'group', group: true, config: [] }], warnings = [];
    const result = applyPatches(base, [{ id: 'g', insert: [{ id: 'a', name: 'plugin', config: 1 }] }, { id: 'a', name: 'plugin', config: 2 }], (...args) => warnings.push(args));
    const file = [{ id: 'g', name: 'group', group: true, config: [] }, { id: 'a', name: 'plugin', config: 1 }];
    const owned = [{ id: 'g', config: [{ id: 'b', name: 'plugin', config: 2 }] }];
    const journal = new Map();
    journalModule.merge(journal, 'a', { kind: 'upsert', created: false, parent: 'g', position: 0, changes: {} });
    journalModule.merge(journal, 'b', { kind: 'upsert', created: false, parent: null, position: 1, changes: {} });
    journalModule.merge(journal, 'b', { kind: 'upsert', created: false, parent: undefined, position: 0, changes: { config: 3 } });
    routeJournal(journal, file, owned, (...args) => warnings.push(args));
    return [result.data[0].config[0].config, base[0].config.length === 0, warnings.length === 0, file.map(item => item.id), owned[0].config.map(item => item.id), file[1].config];
  }, expected: [2, true, true, ['g', 'b'], ['a'], 3] });
  cases.set('L30', { run: () => {
    const journal = new Map();
    journalModule.merge(journal, 'temporary', { kind: 'upsert', created: true, parent: null, position: 0, changes: { name: 'plugin' } });
    journalModule.merge(journal, 'temporary', { kind: 'remove' });
    journalModule.merge(journal, 'a', { kind: 'upsert', created: false, parent: undefined, position: 0, changes: { config: 1 } });
    journalModule.merge(journal, 'a', { kind: 'upsert', created: false, parent: undefined, position: 0, changes: { disabled: true } });
    return [journal.size, Object.keys(journal.get('a').changes).sort()];
  }, expected: [1, ['config', 'disabled']] });
  cases.set('L31', { run: async () => {
    const result = await includeFixture(async (source, ctx, path) => {
    const original = await readFile(path, 'utf8'); await rm(path); await source.update('a', { config: { value: 2 } }); await source.flush();
    const retained = source.journal.size > 0; await writeFile(path, original); await source.stop();
    return [retained, source.journal.size === 0, JSON.parse(await readFile(path, 'utf8'))[0].config.value];
    });
    const persisted = await nestedIncludeFixture(async (source, child, nested, path) => {
      const original = nested.innerFiber;
      await child.update('a', { config: { value: 8 } }); await child.flush(); await source.await(); await source.flush();
      const outer = JSON.parse(await readFile(path, 'utf8')), inner = JSON.parse(await readFile(child.filename, 'utf8'));
      return [outer[0].config.patches[0].config.value, inner[0].config.value, nested.innerFiber === original];
    });
    return [...result, ...persisted];
  }, expected: [true, true, 2, 8, 1, true] });
  cases.set('L32', { run: async () => {
    const result = await includeFixture(async (source, ctx, path) => {
    await writeFile(path, '- id: a\n  name: plugin\n  config:\n    count: 1\n  disabled: true\n'); await source.refresh(); await source.await();
    const location = source.getLocation('a', ['config', 'count']), fallback = source.getLocation('a', ['config', 'missing']);
    await writeFile(path, '- id: a\n  name: plugin\n  config: !!js "1 + \\u0032"\n  disabled: true\n');
    await source.refresh(); await source.await();
    const expression = source.locateExpr('a', ['config'], '1 + 2', 4);
    const line = (await readFile(path, 'utf8')).split('\n')[expression.line - 1];
    return [location.line, location.column, fallback.line, line[expression.column - 1] === '\\'];
    }, { extension: '.yaml' });
    const provenance = await nestedIncludeFixture(async (source, child, nested, path) => {
      const location = child.getLocation('a', ['config', 'value']);
      return !!location && location.filename === path && (await readFile(path, 'utf8')).split('\n')[location.line - 1][location.column - 1] === '2';
    });
    return [...result, provenance];
  }, expected: [4, 12, 3, true, true] });
  cases.set('L33', { run: () => hmrFixture(async (loader, ctx, hmr, path) => {
    let nested = false;
    const result = await hmr.reconcile(async () => {
      try { await hmr.reconcile(() => [path]); } catch (error) { nested = error.message.includes('inside another'); }
      const child = await Promise.resolve().then(async () => { try { await hmr.reconcile(() => [path]); return false; } catch (error) { return error.message.includes('inside another'); } });
      nested &&= child; return [];
    });
    hmr.config.watch = { enabled: true, files: ['plugin.mjs'], debounce: 10 };
    hmr._watch(hmr.ctx);
    const readiness = ctx.std.fs.watch(pathToFileURL(hmr.baseDir), { filter: ['plugin.mjs'] });
    await new Promise(resolve => readiness.on('ready', resolve));
    await componentFile(path, 2);
    const deadline = Date.now() + 3000;
    while (ctx.get('value') !== 2 && Date.now() < deadline) await new Promise(resolve => setTimeout(resolve, 5));
    return [nested, result.aborted.length === 0, result.settled.length === 0, ctx.get('value')];
  }), expected: [true, true, true, 2], seconds: 0.05, samples: 1 });
  cases.set('L34', { run: async () => {
    const edges = new Map([['a', new Set(['shared', 'unchanged'])], ['b', new Set(['shared'])], ['c', new Set(['unchanged'])]]);
    const attempts = ['a', 'b', 'c'].map(name => ({ stale: { urls: [name], modules: new Set([name, ...edges.get(name)]) }, imported: [] }));
    const units = await Hmr.prototype._partition.call({}, attempts, new Set(['shared']), async name => edges.get(name) ?? [], new Set(['unchanged']));
    return units.map(unit => unit.attempts.length).sort();
  }, expected: [1, 2] });
  cases.set('L35', { run: () => hmrFixture(async (loader, ctx, hmr, path) => {
    await writeFile(path, 'throw new Error("broken job");'); const first = await hmr.reconcile(() => [path]);
    await componentFile(path, 3); const second = await hmr.reconcile(() => [path]); return [first.aborted.length, second.settled.length, ctx.get('value')];
  }), expected: [1, 1, 3] });
  cases.set('L36', { run: () => hmrFixture(async (loader, ctx, hmr, path) => {
    const item = loader.resolve('a'), original = item.innerFiber; await componentFile(path, 2); await hmr.reconcile(() => [path]);
    return [item.innerFiber === original, item.innerFiber.config.offset, ctx.get('value')];
  }, { config: { offset: 10 } }), expected: [true, 10, 12] });
  cases.set('L37', { run: async () => {
    const { invalidateResolution, resolveRequest } = await reference('hmr/runtime/index');
    return hmrFixture(async (loader, ctx, hmr, path, directory) => {
      const manifest = join(directory, 'package.json'); await writeFile(manifest, '{"type":"module"}');
      const request = { specifier: './plugin.mjs', parentURL: pathToFileURL(join(directory, 'parent.mjs')).href, attributes: {} };
      resolveRequest(hmr._loader, request);
      const removed = invalidateResolution([manifest]);
      return [removed.some(item => item.specifier === request.specifier && item.parentURL === request.parentURL), invalidateResolution([manifest]).length === 0];
    });
  }, expected: [true, true] });
  registerCli(cases); registerPackages(cases);
}

async function cliFixture(callback) {
  const ctx = new Context(); const cli = new Cli(ctx);
  try { return await callback(cli, ctx); } finally { await ctx.fiber.dispose(); }
}
function registerCli(cases) {
  cases.set('A01', { run: () => {
    const input = new Input.String('“α beta” tail'), first = input.next(), second = input.next(); input.unshift(second);
    const argv = new Input.Argv(['extra', 'value']); return [first.content, input.drain(), argv.next().content, argv.drain()];
  }, expected: ['α beta', 'tail ', 'extra', 'value'] });
  cases.set('A02', { run: () => cliFixture(async cli => cli.command('sum <first:integer> [...rest:integer]').parse(new Input.String('1 2 3')).args), expected: [1, 2, 3] });
  cases.set('A03', { run: () => cliFixture(async cli => {
    cli.define('size', value => value.length);
    const command = cli.command('parse <n:posint> <k:natural> <text:size>').option('--choice <value>', { type: ['a', 'b'] }).option('--pattern <value>', { type: /^[a-z]+$/ });
    const parsed = command.parse(new Input.String('2 0 hello --choice b --pattern word'));
    let rejected = false; try { command.parse(new Input.String('-2 0 hi --choice b --pattern word')); } catch { rejected = true; }
    return [parsed.args, parsed.options.choice, parsed.options.pattern, rejected];
  }), expected: [[2, 0, 5], 'b', 'word', true] });
  cases.set('A04', { run: () => cliFixture(async cli => {
    cli.command('parent'); const command = cli.command('parent.child'); command.action(() => 'child'); command.alias('alias', {}); command.alias('.private', {});
    const first = await cli.execute(new Input.String('parent child')), second = await cli.execute(new Input.String('alias')); command.dispose();
    return [first, second, !cli._aliases.alias, !cli._aliases['.private']];
  }), expected: ['child', 'child', true, true] });
  cases.set('A05', { run: () => cliFixture(async cli => {
    const command = cli.command('options').option('-v, --verbose').option('-q, --quiet').option('-n, --number <value:integer>', { default: 9 }).option('--tag [...value]');
    const first = command.parse(new Input.String('-vq -n=4 --tag a --tag b')), second = command.parse(new Input.String('--no-verbose -n 3'));
    return [first.options.verbose, first.options.quiet, first.options.number, first.options.tag, !('verbose' in second.options)];
  }), expected: [true, true, 4, ['a', 'b'], true] });
  cases.set('A06', { run: () => cliFixture(async (cli, ctx) => {
    cli.command('go').action(async () => 'complete'); const first = await cli.execute(new Input.String('go'));
    ctx.on('cli/execute', () => 'intercepted'); return [first, await cli.execute(new Input.String('missing'))];
  }), expected: ['complete', 'intercepted'] });
  cases.set('A07', { run: () => cliFixture(async cli => {
    const command = cli.command('show <name>', 'Show an entry').option('-v, --verbose', 'Verbose output'); command.alias('display', {}); cli.command('show.inner', 'Nested entry');
    const output = await cli.execute(new Input.String('help show'));
    return ['show', 'name', '--verbose', 'display', 'inner'].map(value => output.includes(value));
  }), expected: [true, true, true, true, true] });
  cases.set('A08', { run: () => cliFixture(async (cli, ctx) => {
    cli.command('take <value>'); ctx.on('cli/error', (command, next) => 'decorated ' + next());
    let output = ''; try { await cli.execute(new Input.String('take')); } catch (error) { output = ctx.waterfall('cli/error', error.command, () => 'Error: ' + error.message); }
    return [output.startsWith('decorated '), output.includes('missing')];
  }), expected: [true, true] });
  cases.set('A09', { run: () => cliFixture(async (cli, ctx) => {
    const runner = await reference('cli-cordis'); ctx.provide('std:fs', { baseUrl: pathToFileURL(process.cwd() + '/') });
    await ctx.use(runner, { daemon: { enabled: false } });
    const output = await cli.execute(new Input.String('--version')); return [output.startsWith('cordis '), !!cli._aliases.run];
  }), expected: [true, true] });
  cases.set('A10', { run: async () => {
    const directory = await mkdtemp(join(tmpdir(), 'cordis-bootstrap-'));
    const token = '__cordis_boot_' + Math.random().toString(16).slice(2);
    const events = ['uncaughtException', 'unhandledRejection']; const old = events.map(name => process.listeners(name));
    const outputErrors = [process.stdout.listeners('error'), process.stderr.listeners('error')];
    try {
      await writeFile(join(directory, 'config.json'), '[]');
      const plugin = join(directory, 'probe.mjs'); await writeFile(plugin, `export const inject=['loader','std:fs']; export function apply(ctx){globalThis[${JSON.stringify(token)}]=ctx;}`);
      const { start } = await reference('cli-cordis/worker/index');
      await start({ baseUrl: pathToFileURL(directory + '/').href, path: 'config.json', daemon: { enabled: false }, prelude: [{ id: 'probe', name: pathToFileURL(plugin).href }] });
      const ctx = globalThis[token]; await ctx.loader.await();
      const result = [!!ctx.loader, !!ctx.std.fs]; await ctx[Context.root].fiber.dispose(); return result;
    } finally {
      delete globalThis[token]; events.forEach((name, index) => process.listeners(name).filter(listener => !old[index].includes(listener)).forEach(listener => process.off(name, listener)));
      [process.stdout, process.stderr].forEach((stream, index) => stream.listeners('error').filter(listener => !outputErrors[index].includes(listener)).forEach(listener => stream.off('error', listener)));
      await rm(directory, { recursive: true, force: true });
    }
  }, expected: [true, true] });
  cases.set('A11', { run: async () => {
    const result = await daemonFixture(false); return [result.count, result.count - 1, result.child.code === 0];
  }, expected: [2, 1, true], seconds: 0.05, samples: 1 });
  cases.set('A12', { run: async () => {
    const started = Date.now(), result = await daemonFixture(true);
    const bounded = Date.now() - started < 30000;
    return [result.child.output.includes('heartbeat timeout'), result.child.code === 0, bounded, await workerSignalFixture('SIGINT'), await workerSignalFixture('SIGTERM')];
  }, expected: [true, true, true, 'SIGINT', 'SIGTERM'], seconds: 0.05, samples: 1 });
}

async function workerSignalFixture(signal) {
  const directory = await mkdtemp(join(tmpdir(), 'cordis-signal-'));
  try {
    const marker = join(directory, 'cleanup'), plugin = join(directory, 'probe.mjs'), driver = join(directory, 'driver.mjs');
    await writeFile(join(directory, 'config.json'), '[]');
    await writeFile(plugin, `import{writeFileSync}from'node:fs';export function apply(ctx){ctx.on('exit',signal=>writeFileSync(${JSON.stringify(marker)},signal));process.stdout.write('READY\\n');setInterval(()=>{},1000);}`);
    await writeFile(driver, `import{start}from ${JSON.stringify(pathToFileURL(join(referenceRoot, 'packages/cli-cordis/lib/worker/index.js')).href)};await start(${JSON.stringify({ baseUrl: pathToFileURL(directory + '/').href, path: 'config.json', daemon: { enabled: true, exitTimeout: 10000 }, prelude: [{ id: 'probe', name: pathToFileURL(plugin).href }] })});`);
    const child = spawn(process.execPath, ['--expose-internals', driver], { stdio: ['ignore', 'pipe', 'pipe'] });
    let output = '', sent = false;
    child.stdout.on('data', chunk => { output += chunk; if (!sent && output.includes('READY')) { sent = true; child.kill(signal); } });
    child.stderr.on('data', chunk => output += chunk);
    const code = await new Promise((resolve, reject) => {
      const timer = setTimeout(() => { child.kill('SIGKILL'); reject(new Error('worker signal deadline exceeded')); }, 60000);
      child.once('error', error => { clearTimeout(timer); reject(error); });
      child.once('close', code => { clearTimeout(timer); resolve(code); });
    });
    if (code !== 0) throw new Error(output);
    return existsSync(marker) ? await readFile(marker, 'utf8') : 'missing cleanup';
  } finally { await rm(directory, { recursive: true, force: true }); }
}

async function daemonFixture(timeout) {
  const directory = await mkdtemp(join(tmpdir(), 'cordis-daemon-'));
  try {
    const count = join(directory, 'count'); const plugin = join(directory, 'probe.mjs');
    await writeFile(join(directory, 'config.json'), '[]');
    await writeFile(plugin, timeout ? 'export function apply(ctx){setInterval(()=>{},1000);}' : `import {existsSync,readFileSync,writeFileSync} from 'node:fs'; export function apply(ctx){const path=${JSON.stringify(count)};const value=existsSync(path)?Number(readFileSync(path,'utf8'))+1:1;writeFileSync(path,String(value));setTimeout(()=>process.exit(value<2?51:0),20);}`);
    const driver = join(directory, 'driver.mjs');
    const moduleURL = name => pathToFileURL(join(referenceRoot, 'packages', name, 'lib/index.js')).href;
    await writeFile(driver, `import {Context} from ${JSON.stringify(moduleURL('core'))}; import Fs from ${JSON.stringify(moduleURL('fs/core'))}; import NodeFs from ${JSON.stringify(moduleURL('fs/node'))}; import Cli,{Input} from ${JSON.stringify(moduleURL('cli'))}; import * as runner from ${JSON.stringify(moduleURL('cli-cordis'))}; const ctx=new Context();await ctx.use(Fs,{baseUrl:${JSON.stringify(pathToFileURL(directory + '/').href)}});await ctx.use(NodeFs);await ctx.use(Cli);await ctx.use(runner,${JSON.stringify({ path: 'config.json', baseUrl: pathToFileURL(directory + '/').href, daemon: { enabled: true, heartbeatTimeout: timeout ? 50 : 0, heartbeatInterval: 0 }, prelude: [{ id: 'probe', name: pathToFileURL(plugin).href }] })});await ctx.std.cli.execute(new Input.String('run --daemon'));`);
    const child = await childProcess(process.execPath, ['--expose-internals', driver]);
    return { child, count: existsSync(count) ? Number(await readFile(count, 'utf8')) : 0 };
  } finally { await rm(directory, { recursive: true, force: true }); }
}

async function projectFixture(callback) {
  const directory = await mkdtemp(join(tmpdir(), 'cordis-package-'));
  // Detect the actual installed executable, without declaring an invented version.
  const version = await childProcess('npm', ['--version']);
  await writeFile(join(directory, 'package.json'), JSON.stringify({ name: 'fixture', version: '1.0.0', packageManager: 'npm@' + version.output.trim() }));
  try { return await callback(directory); } finally { await rm(directory, { recursive: true, force: true }); }
}
async function templateRegistry(callback, { broken = false } = {}) {
  const directory = await mkdtemp(join(tmpdir(), 'cordis-template-'));
  const packageDirectory = join(directory, 'package'); await mkdir(packageDirectory);
  if (!broken) await writeFile(join(packageDirectory, 'package.json'), JSON.stringify({ name: 'template', version: '1.0.0', devDependencies: { unused: '1.0.0' }, workspaces: ['packages/*'] }));
  await writeFile(join(packageDirectory, 'README.md'), 'template\n');
  const require = createRequire(join(referenceRoot, 'packages/create/package.json')); const tar = require('tar');
  const archive = join(directory, 'template.tgz'); await tar.c({ gzip: true, file: archive, cwd: directory }, ['package']);
  const body = await readFile(archive); let registry;
  const server = createServer((request, response) => {
    if (request.url === '/template') response.end(JSON.stringify({ 'dist-tags': { latest: '1.0.0' }, versions: { '1.0.0': { dist: { tarball: registry + '/template.tgz' } } } }));
    else { response.setHeader('Content-Length', body.length); response.end(body); }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve)); registry = 'http://127.0.0.1:' + server.address().port;
  const driver = join(directory, 'create.mjs');
  await writeFile(driver, `import scaffold from ${JSON.stringify(pathToFileURL(join(referenceRoot, 'packages/create/lib/index.js')).href)};await scaffold({name:'cordis',version:'0.1.0',template:'template',timeout:5000});`);
  try { return await callback(registry, directory, driver); }
  finally { await new Promise(resolve => server.close(resolve)); await rm(directory, { recursive: true, force: true }); }
}
function registerPackages(cases) {
  cases.set('P01', { run: () => projectFixture(async directory => {
    const nested = join(directory, 'nested', 'deep'); await mkdir(nested, { recursive: true }); const ctx = new Context();
    try { await filesystem(ctx, nested); const fiber = await ctx.use(PackageManager, { timeout: 1000 }); const manager = ctx.std.packageManager; const info = await manager.agent(); return [manager.root === directory, existsSync(info.executable), !!info.version]; }
    finally { await ctx.fiber.dispose(); }
  }), expected: [true, true, true] });
  cases.set('P02', { run: () => projectFixture(async directory => {
    const { detectAgent } = await reference('package-manager/agent'); const { createEnv } = await reference('package-manager/process');
    const valid = (await detectAgent(directory, createEnv())).info.layout === 'hoisted';
    await writeFile(join(directory, '.npmrc'), 'install-strategy=nested\n'); let rejected = false;
    try { await detectAgent(directory, createEnv()); } catch { rejected = true; } return [valid, rejected];
  }), expected: [true, true] });
  cases.set('P03', { run: async () => {
    const { applyChanges } = await reference('package-manager/manifest'); const original = { dependencies: { Alpha: '^1', Beta: '^1' } };
    const result = applyChanges(structuredClone(original), [['Alpha', null], ['Gamma', '^1']]); return [Object.keys(result.dependencies).sort(), 'Alpha' in original.dependencies];
  }, expected: [['Beta', 'Gamma'], true] });
  cases.set('P04', { run: async () => {
    const ctx = new Context(), manager = new PackageManager(ctx, { timeout: 1000 }), order = [];
    manager._install = async entries => { const value = Number(entries[0][1]); order.push(value); if (value === 1) throw new Error('request failed'); return value; };
    try { const first = manager.install({ value: '1' }).then(() => false, () => true), second = manager.install({ value: '2' }); return [await first, await second, order]; }
    finally { await ctx.fiber.dispose(); }
  }, expected: [true, 2, [1, 2]] });
  cases.set('P05', { run: async () => {
    const { diffState } = await reference('package-manager/state'); const item = (name, version, local = false) => ({ name, version, resolution: version, local, realpath: '/fixture/' + name });
    const before = new Map([['node_modules/a', item('a', '1')], ['node_modules/b', item('b', '1')], ['node_modules/local', item('local', '1', true)]]);
    const after = new Map([['node_modules/a', item('a', '2')], ['node_modules/c', item('c', '1')], ['node_modules/local', item('local', '1', true)]]);
    const result = diffState('/fixture', before, after); return [result.added.map(item => item.name), result.removed.map(item => item.name), result.updated.map(item => item.name)];
  }, expected: [['c'], ['b'], ['a', 'local']] });
  cases.set('P06', { run: async () => {
    const { FileBackup } = await reference('package-manager/backup'); const directory = await mkdtemp(join(tmpdir(), 'cordis-backup-'));
    try { const file = join(directory, 'data'), link = join(directory, 'link'), absent = join(directory, 'absent');
      await writeFile(file, 'before'); await chmod(file, 0o640); await symlink('data', link); const backup = await FileBackup.create([link, absent]);
      await writeFile(file, 'after'); await rm(link); await writeFile(link, 'replacement'); await writeFile(absent, 'created'); await backup.restore();
      return [await readFile(file, 'utf8'), (await lstat(link)).isSymbolicLink(), await readlink(link), !existsSync(absent), (await stat(file)).mode & 0o777];
    } finally { await rm(directory, { recursive: true, force: true }); }
  }, expected: ['before', true, 'data', true, 416] });
  cases.set('P07', { run: async () => {
    const { run, createEnv } = await reference('package-manager/process');
    try { await run('sh', ['-c', 'printf begin; exec sleep 5'], { cwd: process.cwd(), env: createEnv(), timeout: 50, limit: 32 }); return ['completed', false, false]; }
    catch (error) { return [error.message.includes('produced no output') ? 'timeout' : 'failed', error.output.includes('begin'), error.output.length <= 32]; }
  }, expected: ['timeout', true, true], seconds: 0.05, samples: 1 });
  cases.set('P08', { run: () => templateRegistry(async (registry, directory, driver) => {
    const result = await childProcess(process.execPath, [driver, 'Created', '--yes'], { cwd: directory, env: { ...process.env, npm_config_registry: registry } });
    if (result.code !== 0) throw new Error(result.output);
    const project = JSON.parse(await readFile(join(directory, 'Created/package.json'), 'utf8'));
    return [project.name, await readFile(join(directory, 'Created/README.md'), 'utf8')];
  }), expected: ['Created', 'template\n'], seconds: 0.05, samples: 1 });
  cases.set('P09', { run: () => templateRegistry(async (registry, directory, driver) => {
    const target = join(directory, 'Created'); await mkdir(target); await writeFile(join(target, 'old'), 'old');
    const result = await childProcess(process.execPath, [driver, 'Created', '--yes', '--prod'], { cwd: directory, env: { ...process.env, npm_config_registry: registry } });
    if (result.code !== 0) throw new Error(result.output); const project = JSON.parse(await readFile(join(target, 'package.json'), 'utf8'));
    return [!existsSync(join(target, 'old')), !project.devDependencies && !project.workspaces, !existsSync(join(target, 'node_modules')), !result.output.includes('Install and start')];
  }), expected: [true, true, true, true], seconds: 0.05, samples: 1 });
  cases.set('P10', { run: async () => {
    const { stageYarnBin } = await reference('create'); const directory = await mkdtemp(join(tmpdir(), 'cordis-toolchain-'));
    try { await writeFile(join(directory, 'package.json'), '{}'); await mkdir(join(directory, '.yarn/releases'), { recursive: true });
      const target = join(directory, '.yarn/releases/yarn-4.0.0.cjs'); await writeFile(target, 'existing tool'); await writeFile(join(directory, '.yarnrc.yml'), 'yarnPath: .yarn/releases/yarn-4.0.0.cjs\n');
      let fetched = false; await stageYarnBin({ rootDir: directory, registry: 'https://registry.invalid', agent: { name: 'yarn', version: '1.22.0' }, fetcher: async () => { fetched = true; throw new Error('unexpected fetch'); } });
      return [!fetched, existsSync(target)];
    } finally { await rm(directory, { recursive: true, force: true }); }
  }, expected: [true, true] });
  cases.set('P11', { run: () => templateRegistry(async (registry, directory, driver) => {
    const result = await childProcess(process.execPath, [driver, 'Created', '--yes'], { cwd: directory, env: { ...process.env, npm_config_registry: registry } });
    return result.code !== 0 && result.output.includes('invalid package.json');
  }, { broken: true }), expected: true, seconds: 0.05, samples: 1 });
}
