import { Bench } from 'tinybench';
import { readFile, writeFile, rename, mkdir } from 'node:fs/promises';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { cpus, totalmem, arch, platform } from 'node:os';
import { execFileSync } from 'node:child_process';
import { isDeepStrictEqual, inspect } from 'node:util';
import { referenceRoot, referenceVersion } from './reference.mjs';

const benchmarkRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const inventory = JSON.parse(await readFile(resolve(benchmarkRoot, 'features.json'), 'utf8'));
const cases = new Map();
const selected = new Set((process.env.CORDIS_FEATURES ?? '').split(',').filter(Boolean));
for (const [filename, name] of [['core.mjs','registerCore'],['filesystem.mjs','registerFilesystem'],['loader.mjs','registerLoader'],['network.mjs','registerNetwork']]) {
  const prefixes=filename==='core.mjs' ? ['C','E','V'] : filename==='filesystem.mjs' ? ['F'] : filename==='loader.mjs' ? ['L','A','P'] : ['H'];
  if(selected.size && ![...selected].some(id=>prefixes.includes(id[0])))continue;
  const module = await import(new URL(filename, import.meta.url)).catch(error => {
    if (error.code === 'ERR_MODULE_NOT_FOUND' && error.url === new URL(filename, import.meta.url).href) return null;
    throw error;
  });
  if (module) await module[name](cases);
}
const seconds = Number(process.env.CORDIS_BENCH_SECONDS ?? '0.2');
const samples = Number(process.env.CORDIS_BENCH_SAMPLES ?? '100');
if (!(seconds > 0 && Number.isFinite(seconds) && Number.isSafeInteger(samples) && samples >= 30)) throw new Error('Confirmation sampling requires positive seconds and at least 30 samples');
const validateOnly = process.env.CORDIS_VALIDATE_ONLY === 'true';
const output = process.env.CORDIS_NODE_RESULTS ?? resolve(benchmarkRoot, 'results/node.json');
const revision = (directory) => {
  try { return execFileSync('git',['rev-parse','HEAD'],{cwd:directory,encoding:'utf8',stdio:['ignore','pipe','ignore']}).trim(); }
  catch { return 'uncommitted'; }
};
const referenceCommit = revision(referenceRoot);
if (referenceCommit !== inventory.reference_commit) throw new Error('Reference checkout does not match features.json');
const repositoryRoot=resolve(benchmarkRoot,'..');
const changed=execFileSync('git',['status','--porcelain','--untracked-files=normal','--','src','benchmark','Project.toml','Manifest.toml','.github','.gitignore',':(exclude)benchmark/results'],{cwd:repositoryRoot,encoding:'utf8'});
const report = {
  runtime: 'Node.js', version: process.version, cordis_version: await referenceVersion(),
  tool: 'Tinybench', tool_version: JSON.parse(await readFile(new URL('node_modules/tinybench/package.json',import.meta.url),'utf8')).version,
  revision: revision(repositoryRoot)+(changed ? '+dirty' : ''), reference_commit: referenceCommit,
  generated_at: new Date().toISOString(),
  machine: {cpu:cpus()[0].model, architecture:arch(), os:platform(), threads:1, memory_bytes:totalmem()},
  parameters: {seconds,samples,minimum_samples:30,sampling:'fixed-after-pilot',evals:1,gc_enabled:true,validate_only:validateOnly,execution_arguments:process.execArgv,automatic_environment_proxy:process.env.NODE_USE_ENV_PROXY==='1'},
  features: Object.fromEntries(inventory.features.map(feature=>[feature.id,{status:'not_run'}])),
};
async function persist() {
  await mkdir(dirname(output),{recursive:true});
  await writeFile(output+'.tmp',JSON.stringify(report,null,2)+'\n');
  await rename(output+'.tmp',output);
}
const normalize = value => JSON.parse(JSON.stringify(value));
let failures = 0;
await persist();
for (const feature of inventory.features) {
  const id=feature.id;
  if (selected.size && !selected.has(id)) continue;
  let row;
  const scenario=cases.get(id);
  try {
    if (!scenario) row={status:'missing',error:'No upstream scenario registered'};
    else {
      const operation=scenario.run();
      const asynchronous=operation!==null && (typeof operation==='object' || typeof operation==='function') && typeof operation.then==='function';
      const observation=normalize(await operation);
      const expected=normalize(scenario.expected);
      if (!isDeepStrictEqual(observation,expected)) row={status:'mismatch',observation,expected,error:'Cordis observation differs from the feature contract'};
      else if (validateOnly) row={status:'verified',observation,expected};
      else {
        const measure = async (iterations, warmup) => {
          const bench = new Bench({time:0,iterations,warmup,warmupTime:Math.min(50,seconds*200),warmupIterations:2,retainSamples:true,subtractTimerOverhead:false});
          bench.add(id,scenario.run,{async:asynchronous});
          await bench.run();
          const result=bench.tasks[0].result;
          if (result.state!=='completed') throw result.error ?? new Error('Benchmark did not complete: '+result.state);
          return result.latency;
        };
        const pilot = await measure(3,true);
        const target = Math.floor(Math.min(samples,Math.max(30,seconds*1000/pilot.p50)));
        const latency = await measure(target,false);
        if (latency.samplesCount!==target) throw new Error('Confirmation trial did not reach its fixed sample size');
        row={status:'ok',observation,expected,timing:{
          median_ns:latency.p50*1e6,mean_ns:latency.mean*1e6,minimum_ns:latency.min*1e6,
          p99_ns:latency.p99*1e6,stddev_ns:latency.sd*1e6,samples:latency.samplesCount,target_samples:target,
          evaluations_per_sample:1,allocation_bytes:null,allocations:null,
          raw_ns:latency.samples?.map(sample=>sample*1e6),
        }};
      }
    }
  } catch(error) { row={status:'failed',error:inspect(error,{depth:8,colors:false})}; }
  report.features[id]=row;
  if (!['ok','verified'].includes(row.status)) failures++;
  console.log(id,row.status,row.error?.split('\n')[0] ?? '');
  await persist();
}
process.exitCode=failures ? 1 : 0;
