import { fileURLToPath } from 'node:url';

export default {
  root: fileURLToPath(new URL('.', import.meta.url)),
  base: './',
  publicDir: fileURLToPath(new URL('../web-terminal/public', import.meta.url)),
  plugins: [{
    name: 'offline-arkweb-preview',
    transformIndexHtml: {
      order: 'post',
      handler(html) {
        return html.replace('<body>', '<body class="native-preview">')
          .replace('<script type="module" crossorigin', '<script defer')
          .replace('<link rel="stylesheet" crossorigin', '<link rel="stylesheet"');
      }
    }
  }],
  build: {
    outDir: fileURLToPath(new URL('../entry/src/main/resources/rawfile/prototype', import.meta.url)),
    emptyOutDir: true,
    target: 'es2020',
    rollupOptions: { output: { format: 'iife' } }
  }
};
