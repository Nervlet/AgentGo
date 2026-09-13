import http from 'node:http';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = path.dirname(fileURLToPath(import.meta.url));
const allowed = new Set(['index.html', 'app.css', 'app.js', 'icons.js', 'layout.js', 'settings.css', 'settings.js', 'tools.css', 'tools.js', 'native.js', 'native.css']);
const fontRoot = path.resolve(root, '../web-terminal/public/fonts');
const server = http.createServer(async (req, res) => {
  try {
    if (req.method !== 'GET' && req.method !== 'HEAD') { res.writeHead(405).end(); return; }
    const url = new URL(req.url, 'http://localhost');
    const name = url.pathname === '/' ? 'index.html' : url.pathname.slice(1);
    let file;
    if (allowed.has(name)) file = path.join(root, name);
    else if (/^fonts\/(JetBrainsMono|FiraCode|Hack)NerdFontMono-(Regular|Bold)\.ttf$/.test(name)) file = path.join(fontRoot, name.slice(6));
    else { res.writeHead(404).end(); return; }
    const data = await readFile(file);
    const type = file.endsWith('.html') ? 'text/html; charset=utf-8' : file.endsWith('.css') ? 'text/css; charset=utf-8' : file.endsWith('.ttf') ? 'font/ttf' : 'text/javascript; charset=utf-8';
    res.writeHead(200, {'Content-Type': type, 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'});
    res.end(req.method === 'HEAD' ? undefined : data);
  } catch { res.writeHead(500).end('Prototype resource unavailable'); }
});
server.listen(Number(process.env.NERVLET_PROTOTYPE_PORT || 3081), '127.0.0.1', () => console.log('Nervlet prototype: http://127.0.0.1:' + server.address().port));
