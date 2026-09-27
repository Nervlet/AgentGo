"""Loopback-only SSH TCP forwarding fixture; no real hosts or system sshd."""
import asyncio, asyncssh, hmac, json, pathlib, secrets, sys
root = pathlib.Path(sys.argv[1])
password = secrets.token_urlsafe(32)
key = asyncssh.generate_private_key('ssh-ed25519')
(root / 'password').write_text(password)
(root / 'password').chmod(0o600)
class Server(asyncssh.SSHServer):
    def begin_auth(self, username): return True
    def password_auth_supported(self): return True
    def validate_password(self, username, supplied):
        self.denied = username == 'denied'
        return hmac.compare_digest(supplied, password)
    def connection_requested(self, dest_host, dest_port, orig_host, orig_port):
        return not self.denied and dest_host == '127.0.0.1'
    def server_requested(self, host, port):
        return not self.denied and host == '127.0.0.1'
async def main():
    server = await asyncssh.create_server(Server, '127.0.0.1', 0, server_host_keys=[key])
    (root / 'server.json').write_text(json.dumps({'port': server.get_port(), 'fingerprint': key.get_fingerprint()}))
    try: await asyncio.sleep(180)
    finally: server.close(); await server.wait_closed()
asyncio.run(main())
