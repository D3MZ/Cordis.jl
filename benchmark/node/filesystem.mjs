import { reference, Context } from './reference.mjs';
import { mkdtemp, rm, readFile, writeFile, open, unlink, symlink } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';

const { Fs, FsError, createFilter } = await reference('fs');
const { default: MemoryFs } = await reference('fs-memory');
const { default: NodeFs } = await reference('fs-node');
const { TimerService } = await reference('timer');
const environment = await reference('env');
const execute = promisify(execFile);
const encoder = new TextEncoder();
const decoder = new TextDecoder();
const globCases = JSON.parse(await readFile(new URL('../fixtures/filesystem-globs.json',import.meta.url),'utf8')).cases;
const globExpected = [true,true,true,true,true,false,false,false,false,true,true,true,false,true,false,true,false,true,true,false,true,true,false,true,true,true,true,true,true,false,
  ...globCases.flatMap(row=>row.expected)];

async function withMemory(callback, files = {}, baseUrl = 'memory:///app/') {
  const context = new Context();
  const filesystem = new Fs(context, { baseUrl });
  const provider = new MemoryFs(context, { files });
  try { return await callback(context, filesystem, provider); }
  finally { await context.fiber.dispose(); }
}
async function withLocal(callback, Provider = NodeFs) {
  const path = await mkdtemp(join(tmpdir(), 'cordis-feature-'));
  const context = new Context();
  const filesystem = new Fs(context, { baseUrl: pathToFileURL(path + '/').href });
  const provider = new Provider(context);
  try { return await callback(context, filesystem, path, provider); }
  finally { await context.fiber.dispose(); await rm(path, { recursive: true, force: true }); }
}
async function errorCode(callback) {
  try { await callback(); return 'none'; }
  catch (error) { return error.code ?? (error instanceof TypeError ? 'TypeError' : 'Error'); }
}
async function until(predicate, seconds = 5) {
  const deadline = performance.now() + seconds * 1000;
  while (!predicate()) {
    if (performance.now() >= deadline) throw new Error('filesystem witness deadline exceeded');
    await new Promise(resolve => setTimeout(resolve, 2));
  }
}
function restoreEnvironment(previous) {
  for (const [key, value] of previous) {
    if (value === undefined) delete process.env[key];
    else process.env[key] = value;
  }
}
function failingSource(callback = () => {}) {
  return new ReadableStream({
    async pull(controller) { await callback(); controller.error(new Error('injected stream failure')); },
  }, { highWaterMark: 0 });
}
function rangeProvider(provider, range) {
  return { capabilities: range ? { range } : {}, read: provider.read.bind(provider) };
}
class BusyNodeFs extends NodeFs {
  renames = 0;
  async rename(source, destination) {
    this.renames += 1;
    if (this.renames <= 2) throw new FsError('Busy', destination, 'injected rename contention');
    return super.rename(source, destination);
  }
}

export function registerFilesystem(cases) {
  cases.set('F01', { expected: [1, true], run: async () => {
    const context = new Context(); const timer = new TimerService(context);
    await new Promise(resolve => timer.timeout(resolve, 1));
    const pending = timer.timeout(10000).then(() => false, () => true);
    await context.fiber.dispose(); return [1, await pending];
  }});
  cases.set('F02', { expected: [2, false, false, true], run: async () => {
    const context = new Context(); const timer = new TimerService(context); let count = 0;
    await new Promise(resolve => {
      const dispose = timer.interval(() => { count += 1; if (count === 2) { dispose(); resolve(); } }, 1);
    });
    const iterator = timer.interval(1); const first = await iterator.next(); const second = await iterator.next(); const terminal = await iterator.return();
    await context.fiber.dispose(); return [count, first.done, second.done, terminal.done];
  }});
  cases.set('F03', { expected: [true, true, true, 'done', true], run: async () => {
    const context = new Context(); const timer = new TimerService(context); const iterator = timer.interval(10000);
    const pending = [iterator.next(), iterator.next(), iterator.next()]; await iterator.return('done');
    const results = await Promise.all(pending); const terminal = await iterator.next(); const failed = timer.interval(10000);
    const queued = failed.next().then(() => false, () => true);
    try { await failed.throw(new Error('closed')); } catch {}
    const rejected = await queued; await context.fiber.dispose(); return [...results.map(value => value.done), terminal.value, rejected];
  }});
  cases.set('F04', { expected: [1, 3, 4], run: async () => {
    const context = new Context(); const timer = new TimerService(context); const calls = [];
    const trailing = timer.throttle(value => calls.push(value), 50);
    trailing(1); trailing(2); trailing(3); await until(() => calls.length >= 2);
    const leading = timer.throttle(value => calls.push(value), 50, false);
    leading(4); leading(5); await context.fiber.dispose(); return calls;
  }});
  cases.set('F05', { expected: [3], run: async () => {
    const context = new Context(); const timer = new TimerService(context); const calls = [];
    const call = timer.debounce(value => calls.push(value), 10);
    call(1); call(2); call(3); await until(() => calls.length > 0); call.dispose(); call(4);
    await context.fiber.dispose(); return calls;
  }});
  cases.set('F06', { expected: ['mode-local', 'mode-local/suffix', ''], run: async () => {
    const keys = ['NODE_ENV', 'CORDIS_BENCH_VALUE', 'CORDIS_BENCH_JOIN', 'CORDIS_BENCH_EMPTY'];
    const previous = keys.map(key => [key, process.env[key]]);
    try {
      process.env.NODE_ENV = 'cordis-bench'; delete process.env.CORDIS_BENCH_VALUE; delete process.env.CORDIS_BENCH_JOIN; process.env.CORDIS_BENCH_EMPTY = '';
      return await withMemory(async context => {
        await environment.apply(context);
        const snapshot = context.std.env;
        return [snapshot.CORDIS_BENCH_VALUE, snapshot.CORDIS_BENCH_JOIN, snapshot.CORDIS_BENCH_EMPTY];
      }, { app: {
        '.env': 'CORDIS_BENCH_VALUE=base\nCORDIS_BENCH_EMPTY=file', '.env.local': 'CORDIS_BENCH_VALUE=local',
        '.env.cordis-bench': 'CORDIS_BENCH_VALUE=mode', '.env.cordis-bench.local': 'CORDIS_BENCH_VALUE=mode-local\nCORDIS_BENCH_JOIN=$CORDIS_BENCH_VALUE/suffix',
      }});
    } finally { restoreEnvironment(previous); }
  }});
  cases.set('F07', { expected: ['temporary', 'external', true], run: async () => {
    const keys = ['CORDIS_BENCH_POPULATE', 'CORDIS_BENCH_RESTORE']; const previous = keys.map(key => [key, process.env[key]]);
    keys.forEach(key => delete process.env[key]);
    try {
      const observed = await withMemory(async context => {
        await environment.apply(context, { populate: true });
        process.env.CORDIS_BENCH_POPULATE = 'external'; return context.std.env.CORDIS_BENCH_POPULATE;
      }, { app: { '.env': 'CORDIS_BENCH_POPULATE=temporary\nCORDIS_BENCH_RESTORE=owned' }});
      return [observed, process.env.CORDIS_BENCH_POPULATE, !('CORDIS_BENCH_RESTORE' in process.env)];
    } finally { restoreEnvironment(previous); }
  }});
  cases.set('F08', { expected: ['specific', 'general', 'fallback', true], run: () => withMemory(async (context, filesystem) => {
    const specific = new MemoryFs(context, { mount: 'seed:' }); const dispose = filesystem.mount('memory:///app/deep/', specific);
    await filesystem.mkdir('deep', { recursive: true }); await filesystem.file('deep/a').write('specific');
    const first = await filesystem.file('deep/a').text();
    const duplicate = await errorCode(() => filesystem.mount('memory:///app/deep/', specific)) !== 'none';
    await dispose(); const second = await filesystem.file('deep/a').text();
    const fallback = new MemoryFs(context, { mount: 'fallback-seed:' }); filesystem.mount('', fallback);
    await filesystem.file('fallback:///a').write('fallback'); return [first, second, await filesystem.file('fallback:///a').text(), duplicate];
  }, { app: { deep: { a: 'general' } } }) });
  cases.set('F09', { expected: ['memory:///app/other/a%25%3F%23.txt', 'memory:///app/a%5Cb', 'InvalidPath', 'InvalidPath','memory:///app/caf%C3%A9%20!().txt','seed','changed','café !().txt','memory:///app/%E6%95%B0%E5%AD%A6%F0%9F%93%90.txt','unicode'], run: () => withMemory(async (context, filesystem) => {
    const scoped = context.intercept('std:fs', { baseUrl: 'nested/' }).intercept('std:fs', { baseUrl: '../other/' }).std.fs;
    const name='café !().txt',absolute='memory:///app/caf%C3%A9%20!().txt';const before=await filesystem.file(absolute).text();
    await filesystem.file(absolute).write('changed');await filesystem.file(['数学📐.txt']).write('unicode');
    return [scoped.resolve('a%?#.txt').href, filesystem.resolve(['a\\b']).href,
      await errorCode(() => filesystem.resolve(['..'])), await errorCode(() => filesystem.resolve('memory:///a%2Fb')),
      filesystem.resolve([name]).href,before,await filesystem.file(name).text(),filesystem.file(name).name,
      filesystem.resolve(['数学📐.txt']).href,await filesystem.file('memory:///app/%E6%95%B0%E5%AD%A6%F0%9F%93%90.txt').text()];
  },{app:{'café !().txt':'seed'}}) });
  cases.set('F10', { expected: ['later', 'replacement', 'a.txt', 'memory:///app/a.txt'], run: () => withMemory(async (context, filesystem) => {
    const reference = filesystem.file('a.txt'); await reference.write('later'); const first = await reference.text();
    new MemoryFs(context, { mount: 'memory:///app/', files: { 'a.txt': 'replacement' } });
    return [first, await reference.text(), reference.name, reference.toJSON().url];
  }, { app: {} }) });
  cases.set('F11', { expected: ['hello', 'hello', 7, 'he'], run: () => withMemory(async (context, filesystem) => {
    const reference = filesystem.file('text'); const bytes = await reference.bytes(); bytes[bytes.length - 1] = 0;
    const reader = reference.slice(3).stream().getReader(); const chunk = await reader.read(); const partial = decoder.decode(chunk.value.slice(0, 2)); await reader.cancel();
    return [await reference.text(), await reference.text(), (await filesystem.file('json').json()).value, partial];
  }, { app: { text: '\ufeffhello', json: '{"value":7}' } }) });
  cases.set('F12', { expected: ['567', '2345', '', 'TypeError'], run: () => withMemory(async (context, filesystem) => {
    const reference = filesystem.file('a');
    return [await reference.slice(2, 9).slice(-4, -1).text(), await reference.slice(2.5, 5.5).text(), await reference.slice(50, 100).text(), await errorCode(() => reference.slice().write('x'))];
  }, { app: { a: '0123456789' } }) });
  cases.set('F13', { expected: ['234', '678', 'NotFound'], run: () => withMemory(async (context, filesystem, provider) => {
    filesystem.mount('memory:///app/', rangeProvider(provider));
    return [await filesystem.file('a').slice(2, 5).text(), await filesystem.file('a').slice(-4, -1).text(), await errorCode(() => filesystem.file('missing').slice(0, 0).bytes())];
  }, { app: { a: '0123456789' } }) });
  cases.set('F14', { expected: ['abc', 'NotFound', 2], run: () => withMemory(async (context, filesystem) => {
    let consumed = 0; const parts = ['ab', 'c'];
    const stream = new ReadableStream({ pull(controller) {
      if (consumed === parts.length) return controller.close();
      controller.enqueue(encoder.encode(parts[consumed++]));
    } }, { highWaterMark: 0 });
    await filesystem.file('a').write(stream);
    return [await filesystem.file('a').text(), await errorCode(() => filesystem.file('missing/a').write('x')), consumed];
  }, { app: {} }) });
  cases.set('F15', { expected: ['none', 'AlreadyExists', 'foreign'], run: () => withLocal(async (context, filesystem, path, provider) => {
    await filesystem.symlink('missing', 'dangling');
    const rejected = await errorCode(() => filesystem.file('dangling').write('x', { exclusive: true }));
    const primitive = await errorCode(() => provider.write(filesystem.resolve('dangling'), new Blob(['x']).stream(), { exclusive: true, atomic: false }));
    await errorCode(() => filesystem.file('owned').write(failingSource(async () => { await unlink(join(path, 'owned')); await writeFile(join(path, 'owned'), 'foreign'); }), { exclusive: true }));
    return [rejected, primitive, await filesystem.file('owned').text()];
  }) });
  cases.set('F16', { expected: ['new', 384, 3, true], run: () => withLocal(async (context, filesystem, path, provider) => {
    await filesystem.file('a').write('old', { mode: 0o600 }); await filesystem.file('a').write('new', { atomic: true });
    await errorCode(() => filesystem.file('a').write(failingSource(), { atomic: true }));
    const listing = []; for await (const entry of filesystem.readdir('.')) listing.push(entry);
    return [await filesystem.file('a').text(), (await filesystem.stat('a')).mode, provider.renames, listing.every(entry => !entry.name.startsWith('.cordis-'))];
  }, BusyNodeFs) });
  cases.set('F17', { expected: ['bc', 'VersionMismatch', true], run: () => withMemory(async (context, filesystem) => {
    const version = (await filesystem.stat('a')).version; const part = await filesystem.file('a').slice(1).text({ ifMatch: version });
    const written = await filesystem.file('a').write('new', { ifMatch: version });
    return [part, await errorCode(() => filesystem.file('a').write('stale', { ifMatch: version })), written.version !== version];
  }, { app: { a: 'abc' } }) });
  cases.set('F18', { expected: [true, false, 'directory', 'file', 'NotADirectory'], run: () => withMemory(async (context, filesystem) => {
    await filesystem.mkdir('nested/deep', { recursive: true }); await filesystem.access('a', 'write');
    const listing = []; for await (const entry of filesystem.readdir('.')) listing.push(entry);
    return [await filesystem.exists('a'), await filesystem.exists('a/child'), (await filesystem.stat('nested')).type,
      listing.find(entry => entry.name === 'a').type, await errorCode(async () => { for await (const entry of filesystem.readdir('a')) void entry; })];
  }, { app: { a: 'x' } }) });
  cases.set('F19', { expected: [true, 'CrossesDevices', 'DirectoryNotEmpty', false], run: () => withMemory(async (context, filesystem) => {
    const version = (await filesystem.stat('tree/a')).version; await filesystem.rename('tree/a', 'tree/b');
    new MemoryFs(context, { mount: 'other:' }); const cross = await errorCode(() => filesystem.rename('tree/b', 'other:///b'));
    const nonempty = await errorCode(() => filesystem.remove('tree')); const retained = (await filesystem.stat('tree/b')).version === version;
    await filesystem.remove('absent', { force: true }); await filesystem.remove('tree', { recursive: true });
    return [retained, cross, nonempty, await filesystem.exists('tree')];
  }, { app: { tree: { a: 'x' } } }) });
  cases.set('F20', { expected: ['A', 'B', 'K', 'A', 'InvalidPath'], run: () => withMemory(async (context, filesystem) => {
    await filesystem.copy('tree', 'dest', { recursive: true }); new MemoryFs(context, { mount: 'other:' }); await filesystem.copy('tree/a', 'other:///a');
    return [await filesystem.file('dest/a').text(), await filesystem.file('dest/sub/b').text(), await filesystem.file('dest/keep').text(), await filesystem.file('other:///a').text(), await errorCode(() => filesystem.copy('tree', 'tree/inside', { recursive: true }))];
  }, { app: { tree: { a: 'A', sub: { b: 'B' } }, dest: { keep: 'K' } } }) });
  cases.set('F21', { expected: ['value', 'symlink', 'target', 'written', 'InvalidPath', 'CrossesDevices'], run: () => withLocal(async (context, filesystem) => {
    await filesystem.file('target').write('value'); await filesystem.symlink('target', 'link');
    const value = await filesystem.file('link').text(); const kind = (await filesystem.stat('link', { follow: false })).type;
    const linked = await filesystem.readlink('link'); const target = typeof linked === 'string' ? linked : linked.target;
    await filesystem.symlink('missing', 'dangling'); await filesystem.file('dangling').write('written');
    await filesystem.symlink('loop', 'loop'); const cycle = await errorCode(() => filesystem.file('loop').text());
    await filesystem.mkdir('mounted'); new NodeFs(context, { mount: filesystem.resolve('mounted/').href }); await filesystem.symlink('mounted/a', 'cross');
    return [value, kind, target, await filesystem.file('missing').text(), cycle, await errorCode(() => filesystem.file('cross').write('x', { atomic: true }))];
  }) });
  cases.set('F22', { expected: [1, ['first', 'repeat'], 1], run: () => withMemory(async (context, filesystem) => {
    const watcher = filesystem.watch('.'); let ready = 0; let errors = 0; const events = []; let removed;
    watcher.on('ready', () => ready++); await until(() => ready === 1);
    watcher.on('change', () => { events.push('first'); removed(); });
    const callback = () => events.push('repeat'); removed = watcher.on('change', callback); watcher.on('change', callback);
    watcher.on('error', () => errors++); watcher.on('change', () => { throw new Error('listener failure'); });
    await filesystem.file('a').write('y'); await until(() => errors === 1); await watcher.dispose(); await filesystem.file('a').write('z');
    return [ready, events, errors];
  }, { app: { a: 'x' } }) });
  cases.set('F23', { expected: [1, 2, 1], run: async () => {
    const context = new Context(); const filesystem = new Fs(context, { baseUrl: 'memory:///' }); const provider = new MemoryFs(context, { mount: 'seed:' });
    const dispose = filesystem.mount('memory:', provider);
    const watcher = filesystem.watch('.'); let ready = 0; let changes = 0; let temporary = 0;
    watcher.on('ready', () => ready++); watcher.on('change', () => changes++);
    await until(() => ready === 1);
    await filesystem.file('a').write('one'); await dispose();
    await provider.write(new URL('memory:///a'), new Blob(['x']).stream(), {}); filesystem.mount('memory:', provider); await filesystem.file('a').write('two');
    const exact = filesystem.watch('.cordis-123456789abc.tmp'); exact.on('change', () => temporary++); await filesystem.file('.cordis-123456789abc.tmp').write('stage');
    await context.fiber.dispose(); return [ready, changes, temporary];
  }});
  cases.set('F24', { expected: globExpected, run: () => {
    const filter = createFilter(['lib', 'src/**/*.ts', 'packages/*', '!**/.*', '!src/log[!0-9].ts']);
    const first = ['lib/file.txt', 'src/index.ts', 'src/deep/index.ts', 'src/log1.ts', 'packages/a/deep/file.js', 'lib/.hidden.txt', 'src/index.js', 'src/logx.ts', 'other.txt'].map(path => filter(path, false));
    const reincluded = createFilter(['src', '!src/gen', 'src/gen/keep.ts']); const escaped = createFilter(['pkg\\[one\\]/*.ts']);
    const extended=[];
    for(const [pattern,paths] of [['src/*(ab|cd).ts',['src/abcd.ts','src/.ts','src/other.ts']],['src/?(ab).ts',['src/ab.ts','src/.ts','src/abab.ts']],['src/{a,{b,c}}.ts',['src/a.ts','src/b.ts','src/c.ts']],['**.ts',['a.ts','src/a.ts']],['a/**b',['a/b','a/x/b']]]){const predicate=createFilter([pattern]);extended.push(...paths.map(path=>predicate(path,false)));}
    for(const {pattern,paths} of globCases){const predicate=createFilter([pattern]);extended.push(...paths.map(path=>predicate(path,false)));}
    return [...first, reincluded('src', true), reincluded('src/gen', true), reincluded('src/gen/keep.ts', false), reincluded('src/gen/other.ts', false), escaped('pkg[one]/file.ts', false), escaped('pkgo/file.ts', false), createFilter(['./src//a/../*.ts'])('src/b.ts', false), createFilter([])('anything', true),...extended];
  }});
  cases.set('F25', { expected: ['old', 'owned', 1, 1], run: async () => {
    const bytes = encoder.encode('owned');
    return withMemory(async (context, filesystem) => {
      bytes[0] = 0x78; const captured = filesystem.file('a').stream(); await filesystem.file('a').write('new');
      const old = await new Response(captured).text(); const version = (await filesystem.stat('a')).version;
      let entered = 0; let release; const gate = new Promise(resolve => release = resolve);
      const tasks = ['A', 'B'].map(content => errorCode(() => filesystem.file('a').write(new ReadableStream({
        async pull(controller) { entered++; await gate; controller.enqueue(encoder.encode(content)); controller.close(); },
      }, { highWaterMark: 0 }), { ifMatch: version })));
      await until(() => entered === 2); release(); const results = await Promise.all(tasks);
      return [old, await filesystem.file('bytes').text(), results.filter(value => value === 'none').length, results.filter(value => value === 'VersionMismatch').length];
    }, { app: { a: 'old', bytes } });
  }});
  cases.set('F26', { expected: ['abc', 416, 'VersionMismatch', 'IsADirectory', 'NotFound', true], run: () => withLocal(async (context, filesystem) => {
    await filesystem.file('a').write('abcdef', { mode: 0o640 }); const version = (await filesystem.stat('a')).version;
    const before = await filesystem.file('a').slice(0, 3).text({ ifMatch: version }); const written = await filesystem.file('a').write('replaced', { ifMatch: version });
    return [before, (await filesystem.stat('a')).mode, await errorCode(() => filesystem.file('a').write('stale', { ifMatch: version })), await errorCode(() => filesystem.file('.').text()), await errorCode(() => filesystem.file('missing').text()), written.version !== version];
  }) });
  cases.set('F27', { expected: ['234', 'VersionMismatch', true], run: () => withLocal(async (context, filesystem, path) => {
    const fifo = join(path, 'fifo'); await execute('mkfifo', [fifo]);
    const conditional = await errorCode(() => filesystem.file('fifo').bytes({ ifMatch: 'impossible' }));
    const reading = filesystem.file('fifo').slice(2, 5).text(); const writer = await open(fifo, 'w'); await writer.write('0123456789'); await writer.close();
    const bounded = await reading; await symlink(Buffer.from([0xff]), join(path, 'invalid-link'));
    const invalid = await errorCode(() => filesystem.readlink('invalid-link'));
    return [bounded, conditional, invalid === 'InvalidPath'];
  }) });
  cases.set('F28', { expected: [true, false, true], run: () => withLocal(async (context, filesystem) => {
    await filesystem.mkdir('nested', { recursive: true }); await filesystem.file('nested/keep.txt').write('old'); await filesystem.file('nested/skip.log').write('old');
    const watcher = filesystem.watch('.', { filter: ['**/*.txt'] }); const changed = []; let ready = false;
    watcher.on('ready', () => ready = true); watcher.on('change', location => changed.push(location.href));
    await until(() => ready); await filesystem.file('nested/skip.log').write('ignored'); await filesystem.file('nested/keep.txt').write('changed');
    await until(() => changed.length > 0); const first = changed.some(value => value.endsWith('keep.txt')); changed.length = 0;
    await new Promise(resolve => setTimeout(resolve, 60)); // Chokidar coalesces same-path changes for 50 ms.
    await filesystem.file('nested/keep.txt').write('replacement', { atomic: true }); await until(() => changed.length > 0);
    const result = [first, changed.some(value => value.endsWith('skip.log')), changed.some(value => value.endsWith('keep.txt'))];
    await watcher.dispose(); return result;
  }) });
  cases.set('F29', { expected: ['memory', 'local', 'NotSupported', 'NotSupported'], run: async () => {
    const memory = await withMemory(async (context, filesystem, provider) => {
      await filesystem.file('probe').write('memory', { exclusive: true, atomic: true }); const version = (await filesystem.stat('probe')).version;
      const observed = await filesystem.file('probe').text({ ifMatch: version }); await filesystem.remove('probe'); await filesystem.file('probe').write('again');
      filesystem.mount('memory:///app/', rangeProvider(provider));
      return [observed, await errorCode(() => filesystem.file('probe').write('x', { exclusive: true })), await errorCode(() => filesystem.file('probe').bytes({ ifMatch: 'x' }))];
    }, { app: {} });
    const local = await withLocal(async (context, filesystem) => {
      await filesystem.file('probe').write('local', { exclusive: true }); const version = (await filesystem.stat('probe')).version;
      await filesystem.file('probe').write('local', { atomic: true, ifMatch: version }); return filesystem.file('probe').text();
    });
    return [memory[0], local, memory[1], memory[2]];
  }});
  return cases;
}
