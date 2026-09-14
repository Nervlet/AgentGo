"""Loopback-only data-channel fixture; no system sshd or remote machine changes."""
import asyncio
import asyncssh
import hmac
import json
import os
import pathlib
import secrets
import sys

root = pathlib.Path(sys.argv[1])
password = secrets.token_urlsafe(32)
key = asyncssh.generate_private_key('ssh-ed25519')
client_key = asyncssh.generate_private_key('ssh-ed25519')
client_key.write_private_key(root / 'client_key')
(root / 'client_key').chmod(0o600)
(root / 'password').write_text(password)
(root / 'password').chmod(0o600)

class Server(asyncssh.SSHServer):
    def connection_made(self, connection): self.connection = connection
    def begin_auth(self, username): return True
    def password_auth_supported(self): return True
    def public_key_auth_supported(self): return True
    def validate_public_key(self, username, supplied):
        if username == 'disconnect-key': self.connection.abort()
        return False
    def validate_password(self, username, supplied):
        if username == 'disconnect-password': self.connection.abort()
        return username == 'nervlet-test' and hmac.compare_digest(supplied, password)

async def process(proc):
    if proc.term_type is not None:
        proc.stderr.write(b'UNEXPECTED_PTY')
        proc.exit(125)
        return
    if proc.command == 'nervlet-test:binary':
        data = await proc.stdin.read()
        proc.stdout.write(data)
        proc.stdout.write(b'\x00EOF-TAIL\xff')
        proc.stderr.write(b'STERR-ONLY\x00\xff')
        proc.exit(7)
    elif proc.command == 'nervlet-test:large':
        # Exceeds the native output cap, forcing poll backpressure.
        for _ in range(96):
            proc.stdout.write(b'O' * 32768)
            proc.stderr.write(b'E' * 32768)
            await proc.stdout.drain()
        proc.exit(0)
    elif proc.command == 'nervlet-test:wait':
        await proc.stdin.read()
        proc.stdout.write(b'WAIT-EOF-TAIL')
        proc.exit(0)
    else:
        proc.stderr.write(b'UNKNOWN_TEST_COMMAND')
        proc.exit(127)

class Files(asyncssh.SFTPServer):
    def open(self, path, pflags, attrs):
        if path == b'/changed-during-open.bin':
            with (root / 'changed-during-open.bin').open('ab') as changed:
                changed.write(b'!')
        return super().open(path, pflags, attrs)

async def main():
    server = await asyncssh.create_server(Server, '127.0.0.1', 0, server_host_keys=[key],
        process_factory=process, encoding=None,
        sftp_factory=lambda chan: Files(chan, chroot=os.fsencode(root)))
    (root / 'server.json').write_text(json.dumps({'port': server.get_port(), 'fingerprint': key.get_fingerprint()}))
    print('fixture ready', flush=True)
    try: await asyncio.sleep(180)
    finally:
        server.close()
        await server.wait_closed()

asyncio.run(main())
