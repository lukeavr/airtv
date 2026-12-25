// Packages dist/ for the TV, together with the installer for Windows, into dist/AirTV-TV.
import { execFileSync } from 'node:child_process';
import { cpSync, readdirSync, renameSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const out = join(root, 'dist/AirTV-TV');
cpSync(join(root, 'install'), out, { recursive: true });
// The files are already bundled, so LG's tool must not change them.
execFileSync('npx', ['ares-package', '--no-minify', join(root, 'dist/app'), join(root, 'dist/service'), '-o', out], { stdio: 'inherit' });
renameSync(join(out, readdirSync(out).find((name) => name.endsWith('.ipk'))), join(out, 'airtv.ipk'));
