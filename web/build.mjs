import { build } from 'esbuild';
import { copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const out = new URL('../mac/web/', import.meta.url).pathname;
mkdirSync(out, { recursive: true });

const result = await build({
  entryPoints: { editor: 'src/main.js' },
  bundle: true,
  minify: true,
  format: 'iife',
  target: 'safari16',
  outdir: out,
  loader: { '.woff': 'file', '.woff2': 'file', '.ttf': 'file', '.svg': 'dataurl' },
  legalComments: 'none',
  metafile: true,
});
copyFileSync('index.html', out + 'index.html');

// The bundle strips license headers, so ship every bundled package's license text beside it.
const packages = new Set();
for (const input of Object.keys(result.metafile.inputs)) {
  const m = input.match(/node_modules\/((?:@[^/]+\/)?[^/]+)\//g);
  if (m) packages.add(m.at(-1).slice('node_modules/'.length, -1));
}
const notices = [...packages].sort().map((name) => {
  const dir = join('node_modules', name);
  const pkg = JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8'));
  const file = readdirSync(dir).find((f) => /^(licen[cs]e|copying)/i.test(f));
  const text = file ? readFileSync(join(dir, file), 'utf8').trim() : `License: ${pkg.license ?? 'unknown'}`;
  return `${name}@${pkg.version}\n${'-'.repeat(60)}\n${text}\n`;
});
writeFileSync(out + 'THIRD_PARTY_LICENSES.txt', notices.join('\n'));
console.log(`bundled ${packages.size} packages`, existsSync(out + 'editor.js') ? 'ok' : 'missing');
