"""Temporary, authenticated SSH/PTTY fixture. Never changes system sshd configuration."""
import asyncio, asyncssh, os, pty, signal, struct, termios, fcntl, json, secrets, pathlib, hmac, sys
root = pathlib.Path(sys.argv[1]); root.mkdir(exist_ok=True)
password = secrets.token_urlsafe(32)
host_key = asyncssh.generate_private_key('ssh-ed25519')
client_key = asyncssh.generate_private_key('ssh-ed25519')
allowed_fingerprints = {client_key.get_fingerprint()}
if (root / 'generated_key').exists():
    allowed_fingerprints.add(asyncssh.read_private_key(root / 'generated_key').get_fingerprint())
client_key.write_private_key(root / 'client_key')
passphrase = secrets.token_urlsafe(24)
client_key.write_private_key(root / 'client_key_encrypted', passphrase=passphrase)
(root / 'passphrase').write_text(passphrase)
(root / 'empty').write_text('')
(root / 'password').write_text(password)
for path in (root / 'password', root / 'client_key', root / 'client_key_encrypted', root / 'passphrase'): path.chmod(0o600)
class Shell(asyncssh.SSHServerSession):
    def __init__(self): self.fd = None; self.pid = None; self.size = (80, 24, 0, 0)
    def connection_made(self, chan): self.chan = chan
    def pty_requested(self, term, size, modes): self.size = size; return True
    def shell_requested(self): return True
    def session_started(self):
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(root)
            os.execve('/bin/sh', ['sh', '-i'], {**os.environ, 'TERM': 'xterm-256color', 'PS1': 'fixture$ '})
        self.terminal_size_changed(*self.size)
        asyncio.get_running_loop().add_reader(self.fd, self.read)
    def read(self):
        try:
            data = os.read(self.fd, 32768)
            if data: self.chan.write(data)
            else: self.chan.exit(0)
        except OSError: self.chan.exit(0)
    def data_received(self, data, datatype):
        if self.fd is not None: os.write(self.fd, data)
    def terminal_size_changed(self, width, height, pw, ph):
        if self.fd is not None: fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack('HHHH', height, width, ph, pw))
    def connection_lost(self, exc):
        if self.fd is not None:
            asyncio.get_running_loop().remove_reader(self.fd); os.close(self.fd); self.fd = None
        if self.pid:
            try: os.kill(self.pid, signal.SIGHUP); os.waitpid(self.pid, 0)
            except (OSError, ChildProcessError): pass
class Server(asyncssh.SSHServer):
    def begin_auth(self, username): return True
    def password_auth_supported(self): return True
    def public_key_auth_supported(self): return True
    async def validate_password(self, username, supplied):
        valid = username == 'nervlet-test' and hmac.compare_digest(supplied, password)
        if not valid:
            await asyncio.sleep(0.1)  # Let the probe distinguish the new submission from a prior rejected snapshot.
        return valid
    def validate_public_key(self, username, key): return username == 'nervlet-test' and key.get_fingerprint() in allowed_fingerprints
    def session_requested(self): return Shell()
async def main():
    server = await asyncssh.create_server(Server, sys.argv[2], 0, server_host_keys=[host_key], encoding=None)
    (root / 'server.json').write_text(json.dumps({'port': server.get_port(), 'fingerprint': host_key.get_fingerprint(), 'pid': os.getpid()}))
    print('fixture ready', flush=True)
    try: await asyncio.sleep(900)
    finally: server.close(); await server.wait_closed()
asyncio.run(main())
