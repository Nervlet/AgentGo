"""Loopback SFTP-only peer. Python belongs to the test host, never to the target protocol."""
import asyncio, asyncssh, hmac, json, os, pathlib, secrets, sys
root = pathlib.Path(sys.argv[1])
mode = sys.argv[2]
password = secrets.token_urlsafe(32)
key = asyncssh.generate_private_key('ssh-ed25519')
(root / 'password').write_text(password)
(root / 'password').chmod(0o600)
class Server(asyncssh.SSHServer):
    def begin_auth(self, username): return True
    def password_auth_supported(self): return True
    def validate_password(self, username, supplied): return username == 'edit-test' and hmac.compare_digest(supplied, password)
    def session_requested(self): return False  # No exec, shell, Python or Node is available remotely.
class Files(asyncssh.SFTPServer):
    def __init__(self, chan): super().__init__(chan, chroot=os.fsencode(root))
    async def write(self, file_obj, offset, data):
        if mode == 'write-fail': raise asyncssh.SFTPFailure('fixture write failed')
        if mode == 'cancel': await asyncio.sleep(1)
        if mode == 'corrupt' and offset == 0 and data: data = b'!' + data[1:]
        result = super().write(file_obj, offset, data)
        if mode == 'conflict': (root / 'file').write_text('external change')
        if mode == 'disconnect': self.connection.abort()
        return result
    def fsync(self, file_obj):
        if mode == 'no-fsync': raise asyncssh.SFTPOpUnsupported('fixture no fsync')
        return super().fsync(file_obj)
    def posix_rename(self, oldpath, newpath):
        if mode == 'no-rename': raise asyncssh.SFTPOpUnsupported('fixture no atomic rename')
        result = super().posix_rename(oldpath, newpath)
        if mode == 'lost-ack': self.connection.abort()
        return result
    def rename(self, oldpath, newpath):
        (root / 'UNSAFE_RENAME').write_text('must not fall back')
        raise asyncssh.SFTPFailure('ordinary rename forbidden')
async def main():
    server = await asyncssh.create_server(Server, '127.0.0.1', 0, server_host_keys=[key], sftp_factory=Files)
    (root / 'server.json').write_text(json.dumps({'port': server.get_port(), 'fingerprint': key.get_fingerprint()}))
    try: await asyncio.sleep(180)
    finally: server.close(); await server.wait_closed()
asyncio.run(main())
