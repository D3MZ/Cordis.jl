import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, mkdirSync, readdirSync, symlinkSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(fileURLToPath(import.meta.url));
const configuration = JSON.parse(readFileSync(join(root, 'comparisons.json'), 'utf8'));
const run = (args, cwd) => execFileSync('git', args, { cwd, stdio: 'inherit' });

function prepareReference(name) {
  const directory = join(root, '.reference', name);
  mkdirSync(dirname(directory), { recursive: true });
  if (!existsSync(join(directory, '.git'))) run(['clone', '--no-checkout', configuration[name + '_repository'], directory], root);
  const revision = configuration[name + '_commit'];
  run(['fetch', 'origin', revision], directory);
  run(['checkout', '--detach', revision], directory);
  const actual = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: directory, encoding: 'utf8' }).trim();
  if (actual !== revision) throw new Error(name + ' revision mismatch: ' + actual);
  run(['diff', '--exit-code', revision, '--'], directory);
}
for (const name of ['baseline', 'components']) prepareReference(name);

// Keep the ignored directories real: a symlink at the directory itself does not
// match the baseline's trailing-slash gitignore rule and marks its source dirty.
const baselineBenchmark = join(root, '.reference', 'baseline', 'benchmark');
const referenceDirectory = join(baselineBenchmark, '.reference');
mkdirSync(referenceDirectory, { recursive: true });
const cordisLink = join(referenceDirectory, 'cordis');
if (!existsSync(cordisLink)) symlinkSync(join(root, '.reference', 'cordis'), cordisLink, 'dir');
const dependencies = join(root, 'node', 'node_modules');
const baselineDependencies = join(baselineBenchmark, 'node', 'node_modules');
mkdirSync(baselineDependencies, { recursive: true });
for (const name of readdirSync(dependencies)) {
  const target = join(baselineDependencies, name);
  if (!existsSync(target)) symlinkSync(join(dependencies, name), target);
}
