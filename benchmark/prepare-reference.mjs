import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, mkdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const benchmarkRoot = dirname(fileURLToPath(import.meta.url));
const inventory = JSON.parse(readFileSync(join(benchmarkRoot, 'features.json'), 'utf8'));
const referenceRoot = join(benchmarkRoot, '.reference/cordis');
mkdirSync(dirname(referenceRoot), { recursive: true });
const run = (command, args, cwd = referenceRoot) => execFileSync(command, args, { cwd, stdio: 'inherit' });
if (!existsSync(join(referenceRoot, '.git'))) {
  run('git', ['clone', 'https://github.com/cordiverse/cordis.git', referenceRoot], benchmarkRoot);
}
run('git', ['fetch', 'origin', inventory.reference_commit]);
run('git', ['checkout', '--detach', inventory.reference_commit]);
const actual = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: referenceRoot, encoding: 'utf8' }).trim();
if (actual !== inventory.reference_commit) throw new Error(`Reference revision mismatch: ${actual}`);
const yarn = ['exec', '--yes', '--package=@yarnpkg/cli-dist@4.14.1', '--', 'yarn'];
run('npm', [...yarn, 'install', '--immutable']);
run('npm', [...yarn, 'yakumo', 'esbuild']);
