import { defineConfig } from 'vite';

export default defineConfig({
  base: './',
  plugins: [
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
    outDir: '../entry/src/main/resources/rawfile/terminal',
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
