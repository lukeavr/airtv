// Bundles the TV app for Chrome 87 and its service for Node.js 12.21, into dist/.
import { cpSync, mkdirSync, rmSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
rmSync(join(root, 'dist'), { recursive: true, force: true });
for (const part of ['app', 'service']) {
  mkdirSync(join(root, 'dist', part), { recursive: true });
  cpSync(join(root, part, 'static'), join(root, 'dist', part), { recursive: true });
}
await Promise.all([
  build({
    entryPoints: [join(root, 'app/src/main.ts')],
    outfile: join(root, 'dist/app/app.js'),
    bundle: true,
    target: 'chrome87',
    format: 'iife',
  }),
  build({
    entryPoints: [join(root, 'service/src/main.ts')],
    outfile: join(root, 'dist/service/service.js'),
    bundle: true,
    platform: 'node',
    target: 'node12.21',
    format: 'cjs',
    // The TV supplies webos-service. The other two are optional speed-ups for ws, which it works without.
    external: ['webos-service', 'bufferutil', 'utf-8-validate'],
  }),
]);
