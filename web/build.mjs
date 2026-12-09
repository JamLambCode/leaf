import { build } from 'esbuild';
import { copyFileSync, mkdirSync } from 'node:fs';

const out = new URL('../mac/web/', import.meta.url).pathname;
mkdirSync(out, { recursive: true });

await build({
  entryPoints: { editor: 'src/main.js' },
  bundle: true,
  minify: true,
  format: 'iife',
  target: 'safari16',
  outdir: out,
  loader: { '.woff': 'file', '.woff2': 'file', '.ttf': 'file', '.svg': 'dataurl' },
  legalComments: 'none',
});
copyFileSync('index.html', out + 'index.html');
