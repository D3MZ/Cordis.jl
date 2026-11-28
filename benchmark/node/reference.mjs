import { resolve, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { readFile, access, mkdir } from 'node:fs/promises';
import { createRequire } from 'node:module';

export const referenceRoot = resolve(fileURLToPath(new URL('../.reference/cordis', import.meta.url)));
const packages = {
  core: 'core', timer: 'timer', env: 'env', fs: 'fs/core',
  'fs-memory': 'fs/memory', 'fs-node': 'fs/node', loader: 'loader',
  include: 'include', group: 'group', hmr: 'hmr', http: 'http',
  'http-socks': 'http-socks', server: 'server/core', 'server-acl': 'server/acl',
  'server-echo': 'server/echo', 'server-proxy': 'server/proxy',
  'server-static': 'server/static', cli: 'cli', 'cli-cordis': 'cli-cordis',
  'package-manager': 'package-manager', create: 'create', 'logger-console': 'logger-console',
};

// Import actual workspace build products. HMR's module boundaries are retained.
export async function reference(name) {
  const [packageName, ...subpath] = name.split('/');
  const directory = packages[packageName];
  if (!directory) throw new Error(`Unknown reference package: ${name}`);
  const filename = subpath.length ? `${subpath.join('/')}.js` : 'index.js';
  const built = join(referenceRoot, 'packages', directory, 'lib', filename);
  try { await access(built); }
  catch {
    // Upstream's release build bundles entrypoints but only emits declarations
    // for helper modules. Compile those exact sources when a kernel case needs
    // their exported API; never substitute a reimplementation.
    const requireReference=createRequire(join(referenceRoot,'package.json'));
    const esbuild=requireReference('esbuild');
    await mkdir(dirnamePath(built),{recursive:true});
    await esbuild.build({entryPoints:[join(referenceRoot,'packages',directory,'src',filename.replace(/\.js$/,'.ts'))],outfile:built,bundle:true,platform:'node',format:'esm',target:'node24',packages:'external',logLevel:'silent'});
  }
  return import(pathToFileURL(built).href);
}

function dirnamePath(path) { return path.slice(0,path.lastIndexOf('/')); }

export const { Context, Service } = await reference('core');
export async function referenceVersion() {
  return JSON.parse(await readFile(join(referenceRoot, 'packages/core/package.json'), 'utf8')).version;
}
