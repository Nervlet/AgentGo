/** Bundled into a user-launched HiShell script. No credentials in the exported file. */
import fs from 'node:fs';
import path from 'node:path';
import tls from 'node:tls';
import { createHash, randomBytes, publicEncrypt } from 'node:crypto';
import { spawn } from 'node:child_process';

const { O_NOFOLLOW, O_NONBLOCK, O_RDONLY, O_WRONLY, O_APPEND, O_CREAT, O_EXCL } = fs.constants;
const hex = bytes => randomBytes(bytes).toString('hex');
const check = condition => { if (!condition) throw Error('invalid'); };
const expand = dir => dir === '~' || dir.startsWith('~/') ? path.join(process.env.HOME, dir.slice(1)) : dir || process.env.HOME;
function frame(kind, data = '') {
  const payload = Buffer.isBuffer(data) ? data : Buffer.from(String(data));
  const buffer = Buffer.allocUnsafe(5 + payload.length);
  buffer[0] = kind.charCodeAt(0);
  buffer.writeUInt32BE(payload.length, 1);
  payload.copy(buffer, 5);
  return buffer;
}

// The terminal has a genuine controlling PTY. Input and winsize frames never share shell syntax.
const terminal = String.raw`
import os, pty, select, struct, sys, fcntl, termios
shell = os.environ.get('SHELL') or '/usr/bin/zsh'
pid, fd = pty.fork()
if pid == 0:
    os.environ['TERM'] = 'xterm-256color'
    os.execv(shell, [shell, '-i'])
def read(n):
    data = b''
    while len(data) < n:
        chunk = os.read(0,n-len(data))
        if not chunk: sys.exit(0)
        data += chunk
    return data
try:
    while True:
        r, _, _ = select.select([0,fd], [], [])
        if fd in r:
            try: s = os.read(fd, 16384)
            except OSError: break
            if not s: break
            while s: s = s[os.write(1,s):]
        if 0 in r:
            kind, size = struct.unpack('!cI',read(5))
            data = read(size)
            if kind == b'W':
                cols, rows = map(int,data.split())
                fcntl.ioctl(fd,termios.TIOCSWINSZ,struct.pack('HHHH',rows,cols,0,0))
            else:
                while data: data = data[os.write(fd,data):]
finally:
    os.close(fd)
`;

function editable(file) {
  const fd = fs.openSync(file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
  try {
    const st = fs.fstatSync(fd);
    check(st.isFile() && st.size <= 65536 && !(st.mode & 0o7000) && st.nlink === 1);
    const data = Buffer.alloc(st.size);
    check(fs.readSync(fd, data) === st.size && fs.fstatSync(fd).size === st.size);
    const hash = createHash('sha256').update([st.ino,st.mtimeMs,st.mode].join(':')).update(data).digest('hex');
    return { data, hash, mode: st.mode & 0o777 };
  } finally { fs.closeSync(fd); }
}
function edit(dir, request) {
  const a = request.indexOf(10), b = request.indexOf(10, a + 1);
  check((a === 0 || a === 64) && b > a);
  const revision = request.toString('ascii', 0, a);
  const size = Number(request.toString('ascii', a + 1, b));
  check(Number.isInteger(size) && size > 0 && size <= 4096 && b + 1 + size <= request.length);
  let file = fs.realpathSync(expand(dir));
  for (const part of request.toString('utf8', b + 1, b + 1 + size).split('/')) {
    check(part && part !== '.' && part !== '..');
    file = path.join(file, part);
    check(!fs.lstatSync(file).isSymbolicLink());
  }
  let current = editable(file);
  if (revision) {
    if (current.hash !== revision) throw Error('conflict');
    let data = request.subarray(b + 1 + size);
    check(data.length <= 65536 && !data.includes(0));
    if (current.data.includes('\r\n')) data = Buffer.from(data.toString('utf8').replaceAll('\n', '\r\n'));
    const bom = Buffer.from([239,187,191]);
    if (current.data.subarray(0,3).equals(bom)) data = Buffer.concat([bom, data]);
    check(data.length <= 65536);
    const tmp = path.join(path.dirname(file), '.agentgo-' + hex(12));
    const fd = fs.openSync(tmp, 'wx', 0o600);
    try {
      fs.writeFileSync(fd, data);
      fs.fchmodSync(fd, current.mode);
      fs.fsyncSync(fd);
      if (editable(file).hash !== revision) throw Error('conflict');
      fs.renameSync(tmp, file);
    } finally {
      fs.closeSync(fd);
      try { fs.unlinkSync(tmp); } catch {}
    }
    current = editable(file);
  }
  return current.hash + '\n' + current.data.toString('base64');
}

function channel(socket, server) {
  let kind, target, child, fd, source, ended = false, pos = 0;
  let pending = Buffer.alloc(0), body = Buffer.alloc(0);
  const send = (type, data) => socket.write(frame(type, data));
  const finish = (status = 0) => { if (!socket.writableEnded) socket.end(frame('X', status)); };
  const fail = e => {
    if (!socket.writableEnded) socket.end(frame('!', e?.code === 'ENOENT' && kind === 'T' ? 'python' :
      e?.message === 'conflict' ? 'conflict' : 'failed'));
  };
  const pipe = (stream, type) => {
    stream.on('data', data => {
      if (!send(type, data)) { stream.pause(); socket.once('drain', () => stream.resume()); }
    });
    stream.on('error', fail);
  };
  const release = () => {
    if (source) { source.destroy(); fd = undefined; }
    if (fd !== undefined) { const file = fd; fd = undefined; fs.closeSync(file); }
    if (child?.exitCode === null) child.kill();
  };
  socket.once('close', release);
  socket.setTimeout(12000, () => socket.destroy());
  function open(type, data) {
    const at = data.indexOf(10);
    check(at > 0 && at <= 16);
    pos = Number(data.toString('ascii', 0, at));
    check(Number.isSafeInteger(pos) && pos >= 0 && (type === 'U' || pos === 0));
    target = data.toString('utf8', at + 1);
    kind = type;
    socket.setTimeout(0);
    if (kind === 'S') {
      check(target === 'status' || target === 'stop');
      ended = true;
      send('R');
      if (target === 'status') return finish();
      server.getConnections((error, count) => {
        if (error || count !== 1) return finish(1);
        server.close();
        finish();
      });
    } else if (kind === 'C' || kind === 'T') {
      const tty = kind === 'T';
      child = spawn(tty ? 'python3' : '/bin/sh', tty ? ['-u', '-c', terminal] : ['-c', target], {
        cwd: tty ? expand(target) : process.env.HOME, stdio: 'pipe'
      });
      child.once('error', fail);
      child.once('spawn', () => send('R'));
      child.stdin.on('error', e => { if (e.code !== 'EPIPE') fail(e); });
      pipe(child.stdout, 'O');
      pipe(child.stderr, tty ? 'O' : 'E');
      child.once('close', code => finish(code ?? 1));
    } else if (kind === 'D') {
      check(path.isAbsolute(target));
      fd = fs.openSync(target, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
      const before = fs.fstatSync(fd);
      check(before.isFile() && Number.isSafeInteger(before.size));
      send('R', before.size);
      source = fs.createReadStream(target, { fd, autoClose: false, highWaterMark: 65536 });
      pipe(source, 'O');
      source.on('end', () => {
        try {
          const after = fs.fstatSync(fd);
          check(before.size === after.size && before.mtimeMs === after.mtimeMs && before.size === source.bytesRead);
          finish();
        } catch (e) { fail(e); }
      });
    } else if (kind === 'U') {
      check(path.isAbsolute(target));
      fd = fs.openSync(target, O_WRONLY | O_NOFOLLOW | O_NONBLOCK | (pos ? O_APPEND : O_CREAT | O_EXCL), 0o600);
      const st = fs.fstatSync(fd);
      check(st.isFile() && st.nlink === 1 && st.size === pos && (st.mode & 0o7777) === 0o600);
      send('R'); send('B', pos);
    } else if (kind === 'F') send('R');
    else throw Error('invalid');
  }
  function receive(type, data) {
    if (!kind) return open(type, data);
    check(!ended && (type === 'I' || type === 'E' || (type === 'W' && kind === 'T')));
    if (type === 'E') {
      ended = true;
      if (child) return child.stdin.end();
      if (kind === 'F') send('O', edit(target, body));
      else if (kind === 'U') { fs.fsyncSync(fd); release(); }
      else return;
      return finish();
    }
    if (child) {
      if (!child.stdin.write(kind === 'T' ? frame(type, data) : data)) {
        socket.pause(); child.stdin.once('drain', () => socket.resume());
      }
    } else if (kind === 'F') {
      check(body.length + data.length <= 70000);
      body = Buffer.concat([body, data]);
    } else if (kind === 'U') {
      fs.writeFileSync(fd, data); pos += data.length; send('B', pos);
    } else throw Error('invalid');
  }
  socket.on('data', chunk => {
    try {
      pending = Buffer.concat([pending, chunk]);
      while (pending.length >= 5 && !socket.writableEnded) {
        const size = pending.readUInt32BE(1);
        check(size <= 262144);
        if (pending.length < size + 5) break;
        receive(String.fromCharCode(pending[0]), pending.subarray(5, size + 5));
        pending = pending.subarray(size + 5);
      }
    } catch (e) { fail(e); }
  });
}

// Only the exporting app can open the envelope. The public export ID authorizes
// fetching ciphertext, never a shell. Commit only after a second, authenticated connection.
export function serve({ port, state, id, publicKey, notify }) {
  const identity = new WeakMap();
  const saved = fs.existsSync(state) ? JSON.parse(fs.readFileSync(state, 'utf8')) : undefined;
  const valid = saved?.id && /^[0-9a-f]{64}$/.test(saved.key);
  // A replacement launcher only resumes a saved pairing, never creates or replaces one.
  if (!id && !valid) return notify('missing');
  let pending = !!id && (!valid || saved.id !== id);
  const key = pending ? hex(32) : saved.key;
  const envelope = pending ? publicEncrypt({
    key: Buffer.from(publicKey, 'base64'), type: 'spki', format: 'der', oaepHash: 'sha256'
  }, Buffer.from(key)).toString('base64') : '';
  const expiry = Date.now() + 180000;
  const server = tls.createServer({
    minVersion: 'TLSv1.3', maxVersion: 'TLSv1.3', ciphers: 'TLS_AES_128_GCM_SHA256', handshakeTimeout: 5000,
    pskCallback(socket, name) {
      const value = name === 'pair' && pending && Date.now() < expiry ? id.replaceAll('-', '') : name === 'agentgo-v1' ? key : undefined;
      if (!value) return null;
      identity.set(socket, name);
      return Buffer.from(value);
    }
  }, socket => {
    socket.on('error', () => socket.destroy());
    if (identity.get(socket) === 'pair' && pending && Date.now() < expiry) {
      socket.resume();
      return socket.end(Buffer.concat([frame('R'), frame('O', envelope), frame('X', 0)]));
    }
    if (identity.get(socket) !== 'agentgo-v1') return socket.destroy();
    if (pending) {
      if (Date.now() >= expiry) return socket.destroy();
      const tmp = state + '.' + hex(8);
      try {
        fs.writeFileSync(tmp, JSON.stringify({ id, key }), { mode: 0o600, flag: 'wx' });
        fs.renameSync(tmp, state);
        pending = false;
      } catch {
        try { fs.unlinkSync(tmp); } catch {}
        return socket.destroy();
      }
    }
    channel(socket, server);
  });
  server.maxConnections = 24;
  server.on('error', error => notify(error.code === 'EADDRINUSE' ? 'busy' : 'failed'));
  server.listen(port, '127.0.0.1', () => {
    notify(pending ? 'waiting' : 'ready');
    if (pending) setTimeout(() => { if (pending) server.close(); }, 180000).unref();
  });
  return server;
}
