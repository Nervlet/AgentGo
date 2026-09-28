"""Isolated loopback SFTP downloads; no system SSH server or user files."""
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
(root / 'password').write_text(password)
(root / 'password').chmod(0o600)

class Server(asyncssh.SSHServer):
    def begin_auth(self, username): return True
    def password_auth_supported(self): return True
    def validate_password(self, username, supplied):
        return username == 'download-test' and hmac.compare_digest(supplied, password)

class Files(asyncssh.SFTPServer):
    def __init__(self, chan):
        super().__init__(chan, chroot=os.fsencode(root))
    def open(self, path, pflags, attrs):
        if path == b'/denied': raise asyncssh.SFTPPermissionDenied('fixture denied')
        return super().open(path, pflags, attrs)
    def read(self, file_obj, offset, size):
        name = os.fsdecode(file_obj.name)
        if name.endswith('/disconnect'):
            self.connection.abort()
            raise asyncssh.SFTPFailure('disconnected')
        data = super().read(file_obj, offset, size)
        if name.endswith('/changed') and offset == 0:
            with open(name, 'ab') as changed: changed.write(b'changed')
        return data

async def main():
    server = await asyncssh.create_server(Server, '127.0.0.1', 0, server_host_keys=[key], sftp_factory=Files)
    (root / 'server.json').write_text(json.dumps({'port': server.get_port(), 'fingerprint': key.get_fingerprint()}))
    try: await asyncio.sleep(120)
    finally:
        server.close()
        await server.wait_closed()

asyncio.run(main())
