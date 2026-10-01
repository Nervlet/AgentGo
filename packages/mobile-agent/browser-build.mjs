import { fileURLToPath } from 'node:url';
export const src = name => fileURLToPath(new URL('src/' + name, import.meta.url));
export const codemodePlugin = { name: 'browser-codemode', setup(build) {
  build.onResolve({ filter: /^@earendil-works\/pi-codemode$/ }, () => ({ path: src('codemode-browser.mjs') }));
  build.onResolve({ filter: /^@earendil-works\/pi-mcp$/ }, () => ({ path: src('mcp-browser.mjs') }));
  build.onResolve({ filter: /^node:worker_threads$/ }, args => {
    if (args.importer.includes('/pi-codemode/')) return { path: src('codemode-worker-port.mjs') };
  });
} };
