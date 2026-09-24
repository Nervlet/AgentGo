import { defineConfig } from 'vite';
import { captureLocalAssetSources, recordLocalAssets } from '../../scripts/local-assets.mjs';

let buildSources;

export default defineConfig({
  base: './',
  plugins: [
    {
      name: 'local-assets-manifest',
      apply: 'build',
      async buildStart() {
        buildSources = await captureLocalAssetSources('terminal');
      },
      async writeBundle() {
        await recordLocalAssets('terminal', { sources: buildSources });
      }
    },
    {
      name: 'arkweb-classic-assets',
      transformIndexHtml: {
        order: 'post',
        handler(html) {
          return html
            .replace('<script type="module" crossorigin', '<script defer')
            .replace('<link rel="stylesheet" crossorigin', '<link rel="stylesheet"');
        }
      }
    }
  ],
  build: {
    outDir: '../../entry/src/main/resources/rawfile/terminal',
    emptyOutDir: true,
    sourcemap: true,
    target: 'es2020',
    rollupOptions: {
      output: {
        format: 'iife'
      }
    }
  }
});
