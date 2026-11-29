import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { cpus } from 'node:os';
import { Context } from './.reference/cordis/packages/core/lib/index.js';

const inventory = JSON.parse(readFileSync(new URL('features.json', import.meta.url)));
const referenceRoot = new URL('.reference/cordis/', import.meta.url);
const referenceCommit = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: referenceRoot, encoding: 'utf8' }).trim();
assert.equal(referenceCommit, inventory.reference_commit);
const version = JSON.parse(readFileSync(new URL('packages/core/package.json', referenceRoot))).version;
const samples = 1000;
const component = (inject, apply) => ({ inject, apply });

async function lifecycle(context) {
  const events = [];
  const instance = await context.use(() => { events.push(1); return () => { events.push(-1); }; });
  await instance.dispose();
  return events;
}

async function independent(context) {
  const events = [];
  const target = (context, value) => { events.push(value); return () => { events.push(-value); }; };
  const first = await context.use(target, 1);
  const second = await context.use(target, 2);
  await first.dispose();
  await second.dispose();
  return events;
}

async function pending(context) {
  const events = [], states = [];
  const consumer = await context.use(component(['value'], () => { events.push(1); return () => { events.push(-1); }; }));
  states.push(Number(consumer.state === 2));
  const dispose = context.provide('value', 1);
  await consumer.await();
  states.push(Number(consumer.state === 2));
  await dispose();
  await consumer.await();
  states.push(Number(consumer.state === 2));
  await consumer.dispose();
  states.push(Number(consumer.state === 2));
  return [...states, ...events];
}

async function withdrawal(context) {
  const events = [];
  const provider = await context.use(context => { events.push(1); context.provide('value', 1); return () => { events.push(-1); }; });
  const consumer = await context.use(component(['value'], context => { events.push(2); return () => { events.push(-2 * context.value); }; }));
  await provider.dispose();
  await consumer.await();
  await consumer.dispose();
  return events;
}

async function replacement(context) {
  const events = [];
  const first = context.provide('value', 1);
  const consumer = await context.use(component(['value'], () => { events.push(1); return () => { events.push(-1); }; }));
  await first();
  await consumer.await();
  const second = context.provide('value', 1);
  await consumer.await();
  await second();
  await consumer.await();
  await consumer.dispose();
  return events;
}

async function effects(context) {
  const events = [];
  const instance = await context.use(context => {
    context.effect(function* () {
      events.push(1);
      yield () => { events.push(-1); };
      events.push(2);
      return () => { events.push(-2); };
    });
  });
  await instance.dispose();
  return events;
}

const median = values => {
  const ordered = [...values].sort((left, right) => left - right);
  const middle = Math.floor(ordered.length / 2);
  return (ordered[middle - 1] + ordered[middle]) / 2;
};
const execute = async callback => {
  const context = new Context();
  const observation = await callback(context);
  await context.fiber.dispose();
  return observation;
};
const rows = {};
for (const [index, callback] of [lifecycle, independent, pending, withdrawal, replacement, effects].entries()) {
  const feature = inventory.features[index];
  const observation = await execute(callback);
  assert.deepEqual(observation, feature.expected);
  for (let iteration = 0; iteration < samples; iteration++) await execute(callback);
  const raw_ns = [];
  for (let iteration = 0; iteration < samples; iteration++) {
    const start = process.hrtime.bigint();
    const actual = await execute(callback);
    raw_ns.push(Number(process.hrtime.bigint() - start));
    assert.deepEqual(actual, feature.expected);
  }
  rows[feature.id] = { observation, timing: { median_ns: median(raw_ns), raw_ns, samples, target_samples: samples } };
  console.log(feature.id, rows[feature.id].timing.median_ns);
}
const report = { revision: execFileSync('git', ['rev-parse', 'HEAD'], { encoding: 'utf8' }).trim(), version: process.version, cordis_version: version, reference_commit: referenceCommit, cpu: cpus()[0].model, threads: 1, features: rows };
mkdirSync(new URL('results/', import.meta.url), { recursive: true });
writeFileSync(new URL('results/node.json', import.meta.url), JSON.stringify(report));
