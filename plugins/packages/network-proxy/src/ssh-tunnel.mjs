import http from 'node:http';
const [host, port] = process.argv.slice(2);
let proxy;
try { proxy = new URL(process.env.HTTPS_PROXY); } catch { process.exit(1); }
if (!['github.com','ssh.github.com'].includes(host) || !['22','443'].includes(port) || proxy.protocol !== 'http:' || proxy.hostname !== '127.0.0.1') process.exit(1);
const request = http.request({ hostname: proxy.hostname, port: proxy.port, method: 'CONNECT', path: `${host}:${port}`, agent: false,
  headers: { Host: `${host}:${port}`, 'Proxy-Authorization': 'Basic ' + Buffer.from(`${decodeURIComponent(proxy.username)}:${decodeURIComponent(proxy.password)}`).toString('base64') } });
const timer = setTimeout(()=>request.destroy(), 15000);
request.once('connect', (response, socket, head) => {
  clearTimeout(timer);
  if (response.statusCode !== 200) { socket.destroy(); process.exit(1); }
  if (head.length) process.stdout.write(head);
  process.stdin.pipe(socket); socket.pipe(process.stdout);
  socket.on('error', ()=>process.exit(1)); socket.once('close', ()=>process.exit(0));
});
request.once('response', response=>{ response.resume(); process.exit(1); });
request.once('error', ()=>{ clearTimeout(timer); process.stderr.write('GitHub 代理连接失败\n'); process.exit(1); });
request.end();
