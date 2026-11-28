import { Context, Service, reference } from './reference.mjs';

const { DisposableList, Inject } = await reference('core');
const { ConsoleExporter } = await reference('logger-console');
const { patchIsolate, accessGlobal } = await reference('loader/config/isolate');
const states = ['pending', 'loading', 'active', 'failed', 'disposed', 'unloading'];
const deferred = () => {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
};
const component = (inject, apply, extra = {}) => ({ inject, apply, ...extra });
const schema = transform => ({ '~standard': { version: 1, vendor: 'cordis-benchmark', validate: transform } });
const policy = (ctx, name) => Service.prototype[Service.resolveIntercept].call({ ctx, name });
const add = (cases, id, expected, run) => cases.set(id, {
  expected,
  run: async () => {
    const context = new Context();
    try { return await run(context); }
    finally { await context.fiber.dispose(); }
  },
});

export function registerCore(cases) {
  add(cases, 'C01', [1, 2, 3], async ctx => {
    const output = [];
    await ctx.use(() => { output.push(1); });
    class Constructor {
      constructor(ctx, output) { this.output = output; }
      [Service.init]() { this.output.push(2); }
    }
    await ctx.use(Constructor, output);
    await ctx.use({ apply() { output.push(3); } });
    return output.slice();
  });
  add(cases, 'C02', [2, true, 1, 2], async ctx => {
    const target = () => {};
    const first = await ctx.use(target, 1);
    const second = await ctx.use(target, 2);
    return [first.runtime.fibers.length, first.uid !== second.uid, first.config, second.config];
  });
  add(cases, 'C03', [true, 7, 3], async ctx => {
    const old = () => {}, next = () => {};
    const first = await ctx.use(old, 7);
    await ctx.use(next, 9);
    const id = first.uid;
    await Promise.all(ctx.registry.replace(old, next).map(fiber => fiber.await()));
    await ctx.use(old, 3);
    return [first.uid === id, first.config, first.runtime.fibers.length];
  });
  add(cases, 'C04', [2, 3], async ctx => {
    ctx.provide('x', 2);
    const output = [];
    await ctx.use(component({ x: { mult: 3 } }, c => { output.push(c.x, c.fiber.inject.x.mult); }));
    return output;
  });
  add(cases, 'C05', [true, 1, true], async ctx => {
    let calls = 0;
    const fiber = await ctx.use(component(['x'], () => { calls++; }));
    const pending = fiber.state === 0;
    const dispose = ctx.provide('x', 1);
    await fiber.await(); await dispose(); await fiber.await();
    return [pending, calls, fiber.state === 0];
  });
  add(cases, 'C06', [1, 1, true], async ctx => {
    let parents = 0, children = 0, child;
    const parent = await ctx.use(c => { parents++; child = c.inject(['x'], () => { children++; }); });
    const dispose = ctx.provide('x', 1);
    await child; await dispose(); await child;
    return [parents, children, parent.state === 2];
  });
  add(cases, 'C07', [7, true, true], async ctx => {
    const dispose = ctx.provide('x', 7), value = ctx.x;
    let rejected = false;
    try { ctx.provide('x', 8); } catch { rejected = true; }
    await dispose();
    return [value, rejected, ctx.get('x') === undefined];
  });
  add(cases, 'C08', [true, 1], async ctx => {
    let ready = false, calls = 0;
    ctx.reflect.provide('gate', 1, () => ready);
    const fiber = await ctx.use(component(['gate'], () => { calls++; }));
    const pending = fiber.state === 0;
    ready = true; ctx.reflect.notify(['gate']); await fiber.await();
    return [pending, calls];
  });
  add(cases, 'C09', [1, 'two', 1], async ctx => {
    ctx.provide('x', 1);
    let calls = 0, read;
    await ctx.use(component(['x'], c => { calls++; read = () => c.x; }));
    const first = read(); ctx.set('x', 'two');
    return [first, read(), calls];
  });
  add(cases, 'C10', [1, 2, true], ctx => {
    const first = ctx.extend({ answer: 1 }), second = first.extend({ answer: 2 });
    return [first.answer, second.answer, first.fiber === second.fiber];
  });
  add(cases, 'C11', [1, 2, 2, 'pending', 'active', 1, 1, 3, true], async ctx => {
    ctx.provide('x', 1);
    const realm = Symbol('inner'), inner = ctx.isolate('x', realm);
    inner.provide('x', 2);
    const values = [ctx.x, inner.x, ctx.isolate('x', realm).x];
    const oldRealm = Symbol('old'), newRealm = accessGlobal('moving', 'new');
    const entryContext = ctx.isolate('moving', oldRealm);
    const provider = await entryContext.use(c => { c.provide('moving', 3); });
    const binding = [...provider.provisions][0], identity = binding.uid;
    let stops = 0, starts = 0, cleanupValue = 0;
    const previous = await ctx.isolate('moving', oldRealm).use(component(['moving'], c => () => { stops++; cleanupValue = c.moving; }));
    const following = await ctx.isolate('moving', newRealm).use(component(['moving'], () => { starts++; }));
    await patchIsolate({ ctx: entryContext, parent: { ctx }, options: { id: 'provider', isolate: { moving: 'new' } } }, async () => {});
    await previous.await(); await following.await();
    return [...values, states[previous.state], states[following.state], stops, starts, cleanupValue, ctx.isolate('moving', newRealm).reflect._getImpl('moving').uid === identity];
  });
  add(cases, 'C12', 5, async ctx => {
    ctx.provide('x', 5);
    let value, child;
    await ctx.use(component(['x'], c => { child = c.use(d => { value = d.x; }); }));
    await child;
    return value;
  });
  add(cases, 'C13', ['old', true], async ctx => {
    const output = [];
    const provider = await ctx.use(c => { c.provide('x', 'old'); });
    const consumer = await ctx.use(component(['x'], c => () => { output.push(c.x); }));
    await provider.dispose(); await consumer.await();
    return [output[0], ctx.get('x') === undefined];
  });
  add(cases, 'C14', [true, 7], async ctx => {
    await ctx.use(c => { c.provide('x', 7); });
    let denied = false, value;
    await ctx.use(c => { try { void c.x; } catch { denied = true; } value = c.get('x'); });
    return [denied, value];
  });
  add(cases, 'C15', [3, 6, 9], ctx => {
    class Calculator extends Service {
      constructor(c) { super(c, 'calc'); this.bias = 1; }
      [Service.invoke](number) { return number + this.bias + (this[Service.resolveIntercept]().extra ?? 0); }
    }
    new Calculator(ctx);
    return [ctx.calc(2), ctx.intercept('calc', { extra: 3 }).calc(2), ctx.calc[Service.extend]({ bias: 7 })(2)];
  });
  add(cases, 'C16', [41, 1, true], async ctx => {
    ctx.provide('secret', 41);
    let disposed = 0, result;
    class Operation extends Service {
      static inject = ['secret'];
      constructor(c) { super(c, 'operation'); }
      [Service.invoke]() { this.ctx.effect(() => () => { disposed++; }); return this.ctx.secret; }
    }
    const provider = await ctx.use(Operation);
    const consumer = await ctx.use(component(['operation'], c => { result = c.operation(); }));
    await consumer.dispose();
    return [result, disposed, provider.state === 2];
  });
  add(cases, 'C17', [3, 6, 8], ctx => {
    ctx.reflect.namespace('tools'); ctx.provide('tools:value', 3);
    ctx.accessor('double', { get() { return 6; } });
    ctx.provide('box', { value: 8 }); ctx.mixin('box', { value: 'alias' });
    return [ctx.tools.value, ctx.double, ctx.alias];
  });
  add(cases, 'C18', [1, 1], async ctx => {
    let outer = 0, inner = 0;
    const initializers = [];
    class Decorated {
      constructor(c) { this.ctx = c; outer++; for (const initialize of initializers) initialize.call(this); }
      method() { inner++; }
    }
    Inject('x')(Decorated.prototype.method, { kind: 'method', addInitializer: value => initializers.push(value) });
    await ctx.use(Decorated);
    ctx.provide('x', 1);
    for (const runtime of ctx.registry.values()) for (const fiber of runtime.fibers) await fiber.await();
    return [outer, inner];
  });
  add(cases, 'C19', [6, 3, true, true], async ctx => {
    let resolved, rejected = false;
    const target = component([], (c, value) => { resolved = value; }, {
      Config: schema(value => value < 0 ? { issues: [{ message: 'negative' }] } : { value: value * 2 }),
    });
    const fiber = await ctx.use(target, 3);
    try { await fiber.update(-1); } catch { rejected = true; }
    return [resolved, fiber.config, rejected, fiber.state === 2];
  });
  add(cases, 'C20', ['active', 1, 1, true], async ctx => {
    ctx.provide('x', 1);
    const fiber = await ctx.use(component(['x'], c => { c.provide('out', 1); c.effect(() => () => {}, 'marker'); }));
    return [states[fiber.state], Object.keys(fiber.inject).length, fiber.provisions.size, fiber.getEffects().some(effect => effect.label === 'marker')];
  });
  add(cases, 'C21', [4, true], async ctx => {
    ctx.provide('x', 4);
    const output = [], children = [];
    await ctx.use(component(['x'], c => {
      children.push(c.use(d => { output.push(d.x); }));
      children.push(c.isolate('x', c[Context.isolate].x).use(d => {
        let rejected = false; try { void d.x; } catch { rejected = true; } output.push(rejected);
      }));
    }));
    await Promise.all(children);
    return output;
  });
  add(cases, 'C22', [2, 1], () => {
    const list = new DisposableList(), first = { value: 1 }, second = { value: 2 }, third = { value: 3 };
    list.push(first); list.unshift(second); const remove = list.push(third); remove();
    return [...list].map(value => value.value);
  });
  add(cases, 'C23', [1, 2], async ctx => {
    const output = [];
    ctx.effect(() => () => { output.push(1); });
    await ctx.fiber.dispose(); ctx.on('again', () => { output.push(2); }); ctx.emit('again');
    return output.slice();
  });
  add(cases, 'C24', [1, 0], async ctx => {
    let starts = 0, calls = 0;
    await ctx.plugin(() => { starts++; });
    const remove = ctx.on('legacy', () => { calls++; });
    const callbacks = ctx.events.dispatch('emit', ['legacy']); remove(); for (const callback of callbacks) callback();
    return [starts, calls];
  });

  add(cases, 'E01', 1, async ctx => {
    let output = 0; const dispose = ctx.effect(() => () => { output++; }); await dispose(); return output;
  });
  add(cases, 'E02', [1, 2], async ctx => {
    const output = [];
    const dispose = ctx.effect(async () => { output.push(1); return async () => { output.push(2); }; });
    await dispose(); return output;
  });
  add(cases, 'E03', [0, 2, 1], async ctx => {
    const output = [], entered = deferred(), gate = deferred();
    const dispose = ctx.effect(async function* () {
      try {
        yield () => { output.push(1); };
        entered.resolve(); await gate.promise;
        yield () => { output.push(2); };
        yield () => { output.push(3); };
      } finally { output.push(0); }
    });
    await entered.promise; const disposing = dispose(); gate.resolve(); await disposing;
    return output;
  });
  add(cases, 'E04', [3, 2, 1], async ctx => {
    const output = [];
    const dispose = ctx.effect(function* () {
      yield () => { output.push(1); };
      yield async () => { output.push(2); };
      return () => { output.push(3); };
    });
    await dispose(); return output;
  });
  add(cases, 'E05', [1, 1], async ctx => {
    let count = 0;
    const dispose = ctx.effect(() => ctx.effect(() => () => { count++; }, 'child'), 'parent');
    const size = ctx.fiber.getEffects().length;
    await dispose(); return [size, count];
  });
  add(cases, 'E06', 1, async ctx => {
    let count = 0; const dispose = ctx.effect(() => () => { count++; }); await dispose(); await dispose(); return count;
  });
  add(cases, 'E07', [0, 1], async ctx => {
    let count = 0; const dispose = ctx.effect(() => () => { count++; }); ctx.fiber.leak(dispose);
    await ctx.fiber.dispose(); const before = count; await dispose(); return [before, count];
  });
  add(cases, 'E08', ['parent', 'child'], ctx => {
    ctx.effect(() => ctx.effect(() => () => {}, 'child'), 'parent');
    const metadata = ctx.fiber.getEffects()[0]; return [metadata.label, metadata.children[0].label];
  });
  add(cases, 'E09', ['pending', 'loading', 'active', 'unloading', 'disposed'], async ctx => {
    const gate = deferred(), entered = deferred();
    const fiber = await ctx.use(component(['x'], async () => { entered.resolve(); await gate.promise; }));
    const output = [states[fiber.state]];
    ctx.on('internal/status', current => { if (current === fiber) output.push(states[current.state]); });
    ctx.provide('x', 1); await entered.promise; gate.resolve(); await fiber.await(); await fiber.dispose();
    return output;
  });
  add(cases, 'E10', [1, 1, true], async ctx => {
    let starts = 0, stops = 0;
    const fiber = await ctx.use(component(['x'], () => { starts++; return () => { stops++; }; }));
    const dispose = ctx.provide('x', 1); await fiber.await(); await dispose(); await fiber.await();
    return [starts, stops, fiber.state === 0];
  });
  add(cases, 'E11', 2, async ctx => {
    let starts = 0;
    const first = ctx.provide('x', 1);
    const fiber = await ctx.use(component(['x'], () => { starts++; }));
    await first(); ctx.provide('x', 1); await fiber.await(); return starts;
  });
  add(cases, 'E12', [0, 1], async ctx => {
    const gate = deferred(), entered = deferred(); let starts = 0;
    const provider = ctx.use(async c => { c.provide('x', 1); entered.resolve(); await gate.promise; });
    await entered.promise;
    const consumer = await ctx.use(component(['x'], () => { starts++; }));
    const before = starts; gate.resolve(); await provider; await consumer.await(); return [before, starts];
  });
  add(cases, 'E13', ['consumer', 'provider'], async ctx => {
    const output = [];
    const provider = await ctx.use(c => { c.provide('x', 1); return () => { output.push('provider'); }; });
    await ctx.use(component(['x'], c => () => { if (c.x === 1) output.push('consumer'); }));
    await provider.dispose(); return output;
  });
  add(cases, 'E14', [1, 2, 3], async ctx => {
    const output = [], gate = deferred(), entered = deferred();
    const fiber = ctx.use(async function* () {
      output.push(1); entered.resolve(); await gate.promise; output.push(2);
      yield () => { output.push(3); };
      output.push(4);
    });
    await entered.promise; const disposing = fiber.dispose(); gate.resolve(); await disposing;
    return output;
  });
  add(cases, 'E15', [0, 3], async ctx => {
    const output = [], gate = deferred(), entered = deferred();
    const fiber = ctx.use(async (c, config) => { output.push(config); if (config === 0) { entered.resolve(); await gate.promise; } }, 0);
    await entered.promise; fiber.update(1); fiber.update(2); fiber.update(3); gate.resolve(); await fiber;
    return output;
  });
  add(cases, 'E16', [1, true], async ctx => {
    let count = 0;
    const fiber = ctx.use(c => { c.effect(() => () => { count++; }); throw new Error('setup'); });
    try { await fiber; } catch {}
    return [count, fiber.state === 3];
  });
  add(cases, 'E17', [1, 1, 2, true], async ctx => {
    let attempts = 0;
    const fiber = ctx.use((c, succeed) => { attempts++; if (!succeed) throw new Error('retry'); }, false);
    try { await fiber; } catch {}
    const first = attempts; try { await fiber.restart(); } catch {}
    const second = attempts; await fiber.update(true);
    return [first, second, attempts, fiber.state === 2];
  });
  add(cases, 'E18', ['second-start', 'first', 'second-end'], async ctx => {
    const output = [], gate = deferred();
    const fiber = await ctx.use(c => {
      c.effect(() => () => { output.push('first'); gate.resolve(); });
      c.effect(() => async () => { output.push('second-start'); await gate.promise; output.push('second-end'); });
    });
    await fiber.dispose(); return output;
  });
  add(cases, 'E19', ['failed', 'sibling'], async ctx => {
    const output = [];
    const fiber = await ctx.use(c => {
      c.effect(() => () => { output.push('sibling'); });
      c.effect(function* () { yield () => { output.push('skipped'); }; yield () => { output.push('failed'); throw new Error('cleanup'); }; });
    });
    await fiber.dispose(); return output;
  });
  add(cases, 'E20', [1, true], async ctx => {
    let count = 0, child;
    const parent = await ctx.use(c => { child = c.use(() => () => { count++; }); });
    await child; await parent.dispose(); return [count, child.uid === null];
  });
  add(cases, 'E21', ['second', 'first'], async ctx => {
    const output = [], children = [];
    const parent = await ctx.use(c => {
      children.push(c.use(() => () => { output.push('first'); }));
      children.push(c.use(() => () => { output.push('second'); }));
    });
    await Promise.all(children); await parent.dispose(); return output;
  });
  add(cases, 'E22', [1, 6, 3], async ctx => {
    let starts = 0, value;
    const fiber = await ctx.use(component([], (c, config) => {
      starts++; value = config; c.on('internal/update', config => { value = config; });
    }, { Config: schema(value => ({ value: value * 2 })) }), 1);
    await fiber.update(3); return [starts, value, fiber.config];
  });
  add(cases, 'E23', [true, 2, true], async ctx => {
    const pending = await ctx.use(component(['missing'], () => {})); let starts = 0;
    const fiber = await ctx.use(() => { starts++; }); await fiber.restart(); await ctx.fiber.dispose();
    return [pending.uid === null, starts, ctx.fiber.uid === 0];
  });
  add(cases, 'E24', [true, true, true], async ctx => {
    const pending = await ctx.use(component(['missing'], () => {}));
    let first = false, second = false, third = false;
    try { pending.ctx.effect(() => () => {}); first = true; } catch {}
    const failed = ctx.use(() => { throw new Error('failure'); }); try { await failed; } catch {}
    try { failed.ctx.effect(() => () => {}); second = true; } catch {}
    await pending.dispose(); try { pending.ctx.effect(() => () => {}); } catch { third = true; }
    return [first, second, third];
  });

  add(cases, 'V01', [1, 2, 3], async ctx => {
    ctx.provide('x', {}); let output;
    await ctx.intercept('x', { b: 2 }).intercept('x', { c: 3 }).use(component({ x: { a: 1 } }, c => {
      const resolved = policy(c, 'x'); output = [resolved.a, resolved.b, resolved.c];
    }));
    return output;
  });
  add(cases, 'V02', [1, 2, 1], async ctx => {
    ctx.provide('x', {}); const config = { value: 1 }; let calls = 0, read;
    await ctx.intercept('x', config).use(component(['x'], c => { calls++; read = () => policy(c, 'x').value; }));
    const first = read(); config.value = 2; return [first, read(), calls];
  });
  add(cases, 'V03', [0, 1, 2, 2], ctx => {
    const output = [];
    ctx.on('x', () => { output.push(2); });
    ctx.once('x', () => { output.push(1); }, { prepend: true });
    ctx.on('x', () => { output.push(0); }, { global: true, prepend: true });
    ctx.emit({ [Context.filter]: () => false }, 'x'); ctx.emit('x'); ctx.emit('x');
    return [0, ...output.filter(value => value !== 0)];
  });
  add(cases, 'V04', [1, 2], ctx => {
    const output = []; ctx.on('x', () => { output.push(1); }); ctx.on('x', () => { output.push(2); }); ctx.emit('x'); return output;
  });
  add(cases, 'V05', [2, 2], async ctx => {
    let calls = 0, errors = 0;
    ctx.on('x', () => { calls++; throw new Error('sync'); });
    ctx.on('x', async () => { calls++; throw new Error('async'); });
    try { await ctx.parallel('x'); } catch (error) { errors = error.errors.length; }
    return [calls, errors];
  });
  add(cases, 'V06', [7, 1], async ctx => {
    let calls = 0; ctx.on('x', () => {}); ctx.on('x', async () => { calls++; return 7; }); ctx.on('x', () => { calls += 10; return 8; });
    return [await ctx.serial('x'), calls];
  });
  add(cases, 'V07', [0, ''], ctx => {
    ctx.on('a', () => false); ctx.on('a', () => 0); ctx.on('a', () => 7);
    ctx.on('b', () => null); ctx.on('b', () => ''); return [ctx.bail('a'), ctx.bail('b')];
  });
  add(cases, 'V08', [1, 2, 3, 4, true], ctx => {
    const output = [];
    ctx.on('x', next => { output.push(1); next(); output.push(4); });
    ctx.on('x', next => { output.push(2); next(); });
    ctx.waterfall('x', () => { output.push(3); });
    ctx.on('bad', next => { next(); next(); }); let rejected = false;
    try { ctx.waterfall('bad', () => {}); } catch { rejected = true; }
    return [...output, rejected];
  });
  add(cases, 'V09', [1, 1, 3], ctx => {
    const output = []; let remove;
    ctx.on('x', () => { output.push(1); remove(); ctx.on('x', () => { output.push(3); }); });
    remove = ctx.on('x', () => { output.push(2); }); ctx.emit('x'); ctx.emit('x'); return output;
  });
  add(cases, 'V10', [2, 1], async ctx => {
    let plugins = 0, dispatches = 0;
    ctx.on('internal/plugin', () => { plugins++; }); ctx.on('internal/dispatch', () => { dispatches++; });
    const fiber = await ctx.use(() => {}); ctx.emit('x'); await fiber.dispose(); return [plugins, dispatches];
  });
  add(cases, 'V11', 1, async ctx => {
    let calls = 0;
    class Operation extends Service {
      constructor(c) { super(c, 'operation'); }
      [Service.invoke]() { this.ctx.effect(() => () => { calls++; }); }
    }
    await ctx.use(Operation);
    const listener = await ctx.use(c => { c.on('x', operation => { operation(); }); });
    ctx.emit('x', ctx.get('operation')); await listener.dispose(); return calls;
  });
  add(cases, 'V12', ['worker', 'info', true], async ctx => {
    const fiber = await ctx.use({ name: 'Worker', apply(c) { c.logger.info('value'); } });
    const message = ctx.logger.buffer.at(-1); return [message.name, message.type, message.fiber.deref() === fiber];
  });
  add(cases, 'V13', [['warn'], ['warn', 'error']], ctx => {
    ctx.logger.bufferSize = 2; const output = [];
    const dispose = ctx.logger.exporter({ levels: { default: 1 }, export: message => { output.push(message.type); } });
    ctx.logger.info('one'); ctx.logger.warn('two'); dispose(); ctx.logger.error('three');
    return [output, ctx.logger.buffer.map(message => message.type)];
  });
  add(cases, 'V14', [true, 2], ctx => {
    const output = [];
    class Capture extends ConsoleExporter { export(message) { output.push(this.render(message)); } }
    new Capture(ctx, { colors: false, showTime: '' }); ctx.logger('render').info('hello\nworld');
    const rendered = output.join('\n'); return [rendered.includes('hello'), rendered.split('\n').length];
  });
}
