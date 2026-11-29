import { execFileSync } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repositoryRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const allowedEvents = new Set(['push', 'workflow_dispatch']);
const files = ['README.md', 'benchmark/results/latest.json', 'benchmark/results/report.md', 'benchmark/results/architecture.svg'];
const gitEnvironment = { ...process.env };
if (process.env.GITHUB_TOKEN) {
  const host = new URL(process.env.GITHUB_SERVER_URL ?? 'https://github.com').host;
  gitEnvironment.GIT_CONFIG_COUNT = '1';
  gitEnvironment.GIT_CONFIG_KEY_0 = `http.https://${host}/.extraheader`;
  gitEnvironment.GIT_CONFIG_VALUE_0 = 'AUTHORIZATION: basic ' + Buffer.from(`x-access-token:${process.env.GITHUB_TOKEN}`).toString('base64');
}
const git = (...args) => execFileSync('git', args, { cwd: repositoryRoot, env: gitEnvironment, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim();
const skip = reason => console.log(`Benchmark publication skipped: ${reason}`);

async function main() {
  if (!allowedEvents.has(process.env.GITHUB_EVENT_NAME) || process.env.GITHUB_REF !== 'refs/heads/main') return skip('only push/main and a manual main run can publish');
  const source = process.env.GITHUB_SHA;
  if (!/^[a-f0-9]{40}$/.test(source ?? '')) throw new Error('GITHUB_SHA is missing or malformed');
  const report = JSON.parse(await readFile(resolve(repositoryRoot, files[1]), 'utf8'));
  if (report.source_revision !== source || !report.readme_updated || report.counts?.total !== 180) throw new Error('Generated results do not describe this source commit and complete feature inventory');
  if (!['passed', 'failed'].includes(report.status)) throw new Error('Generated report has an invalid status');
  if (git('rev-parse', 'HEAD') !== source) return skip('checkout no longer points at the benchmarked source commit');
  git('fetch', '--no-tags', 'origin', 'main:refs/remotes/origin/main');
  if (git('rev-parse', 'refs/remotes/origin/main') !== source) return skip('origin/main changed while benchmarks were running');

  git('add', '--', ...files);
  const staged = git('diff', '--cached', '--name-only').split('\n').filter(Boolean);
  if (staged.some(filename => !files.includes(filename))) throw new Error('Refusing to include unrelated staged files in the benchmark report commit');
  if (!staged.length) return skip('generated report is unchanged');
  git('-c', 'user.name=github-actions[bot]', '-c', 'user.email=41898282+github-actions[bot]@users.noreply.github.com',
    'commit', '-m', `docs: record benchmarks for ${source.slice(0, 12)} [skip ci]`);
  try {
    git('push', 'origin', 'HEAD:refs/heads/main');
    console.log(`Published benchmark report for ${source}.`);
  } catch (error) {
    // A concurrent source push wins; do not rebase a report onto unmeasured code.
    git('fetch', '--no-tags', 'origin', 'main:refs/remotes/origin/main');
    if (git('rev-parse', 'refs/remotes/origin/main') !== source) return skip('origin/main changed before the normal fast-forward push');
    throw error;
  }
}
await main();
