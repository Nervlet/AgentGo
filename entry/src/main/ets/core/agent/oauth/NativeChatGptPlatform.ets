import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { socket } from '@kit.NetworkKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { readSettingsFile, writeSettingsFile } from '../../storage/SettingsFile';
import { ChatGptPlatform, ChatGptCallback, ChatGptIdentity, ChatGptTransport, CHATGPT_JWKS_URL, chatGptCallbackFields } from './ChatGptOAuth';
import { OAuthCancellation } from './CodexOAuth';
import { OpenAIClaims, OpenAIJwtHeader, OpenAIJwk, validateChatGptClaims, rsaSpki } from './ChatGptIdentity';
interface OpenAIKeySet { keys: OpenAIJwk[]; }
function decode(value: string): Uint8Array {
  if (!/^[A-Za-z0-9_-]+$/.test(value)) throw new Error(localized($r('app.string.agent_invalid_chatgpt_identity_token_485')));
  let base64 = value.replace(/-/g, '+').replace(/_/g, '/'); while (base64.length % 4) base64 += '=';
  return new util.Base64Helper().decodeSync(base64);
}
function base64url(value: Uint8Array): string { return new util.Base64Helper().encodeToStringSync(value).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''); }
function decodeText(value: string): string { return new util.TextDecoder('utf-8', { fatal: true }).decodeToString(decode(value)); }

export class NativeChatGptPlatform implements ChatGptPlatform {
  private context: common.UIAbilityContext;
  private transport: ChatGptTransport;
  constructor(context: common.UIAbilityContext, transport: ChatGptTransport) { this.context = context; this.transport = transport; }
  hostId(): string {
    const path = this.context.filesDir + '/chatgpt-host-id';
    const saved = readSettingsFile(path, 100);
    if (saved && /^urn:uuid:[a-f0-9-]{36}$/.test(saved)) return saved;
    if (saved) throw new Error(localized($r('app.string.agent_invalid_chatgpt_device_id_check_app_data_486')));
    const id = 'urn:uuid:' + util.generateRandomUUID(); writeSettingsFile(path, id); return id;
  }
  random(): string { return base64url(cryptoFramework.createRandom().generateRandomSync(32).data); }
  async challenge(verifier: string): Promise<string> {
    const md = cryptoFramework.createMd('SHA256'); await md.update({ data: new util.TextEncoder().encodeInto(verifier) });
    return base64url((await md.digest()).data);
  }
  async verify(token: string, clientId: string, nonce: string | undefined, cancellation: OAuthCancellation): Promise<ChatGptIdentity> {
    try {
      if (token.length > 32000) throw new Error('invalid');
      const parts = token.split('.'); if (parts.length !== 3) throw new Error('invalid');
      const header = JSON.parse(decodeText(parts[0])) as OpenAIJwtHeader;
      if (header.alg !== 'RS256' || typeof header.kid !== 'string' || header.kid.length > 200) throw new Error('invalid');
      const response = await this.transport.get(CHATGPT_JWKS_URL, cancellation); cancellation.check();
      if (response.status !== 200) throw new Error('invalid');
      const keys = JSON.parse(response.body) as OpenAIKeySet;
      if (!Array.isArray(keys.keys) || keys.keys.length > 50) throw new Error('invalid');
      const matches = keys.keys.filter((key: OpenAIJwk) => key.kid === header.kid && key.kty === 'RSA' && (!key.alg || key.alg === 'RS256') && (!key.use || key.use === 'sig'));
      if (matches.length !== 1) throw new Error('invalid');
      const n = decode(matches[0].n);
      const e = decode(matches[0].e);
      const spki = rsaSpki(n, e);
      const pair = await cryptoFramework.createAsyKeyGenerator('RSA' + n.length * 8).convertKey({ data: spki }, null);
      const verify = cryptoFramework.createVerify('RSA' + n.length * 8 + '|PKCS1|SHA256'); await verify.init(pair.pubKey);
      if (!await verify.verify({ data: new util.TextEncoder().encodeInto(parts[0] + '.' + parts[1]) }, { data: decode(parts[2]) })) throw new Error('invalid');
      const claims = JSON.parse(decodeText(parts[1])) as OpenAIClaims;
      validateChatGptClaims(claims, clientId, nonce, Date.now()); cancellation.check();
      return { subject: claims.sub, accountId: 'siwc-' + await this.challenge(claims.iss + '\n' + claims.sub) };
    } catch (_) { cancellation.check(); throw new Error(localized($r('app.string.agent_chatgpt_identity_signature_verification_failed_check_the_network_and_487'))); }
  }
  async listen(state: string, cancellation: OAuthCancellation): Promise<ChatGptCallback> {
    cancellation.check();
    const server = socket.constructTCPSocketServerInstance();
    const clients: Set<socket.TCPSocketConnection> = new Set<socket.TCPSocketConnection>();
    let timer = -1;
    let settled = false;
    let resolveCallback: (value: string) => void = (): void => {};
    let rejectCallback: (error: Error) => void = (): void => {};
    const result = new Promise<string>((resolve, reject) => { resolveCallback = resolve; rejectCallback = reject; });
    result.catch(() => {});
    let unsubscribe: () => void = (): void => {};
    const close = (): void => {
      if (!settled) { settled = true; rejectCallback(new Error(localized($r('app.string.agent_sign_in_callback_closed_try_again_488')))); }
      if (timer !== -1) clearTimeout(timer); unsubscribe();
      clients.forEach((client: socket.TCPSocketConnection) => { client.close().catch(() => {}); }); clients.clear();
      server.close().catch(() => {});
    };
    try {
      await server.listen({ address: '127.0.0.1', port: 0, family: 1 }); cancellation.check();
      const address = await server.getLocalAddress();
      const redirectUri = 'http://127.0.0.1:' + address.port + '/auth/callback';
      server.on('connect', (client: socket.TCPSocketConnection) => {
        if (clients.size >= 4 || settled) { client.close().catch(() => {}); return; }
        clients.add(client); let text = '';
        let handling = false;
        const timeout = setTimeout(() => { clients.delete(client); client.close().catch(() => {}); }, 10000);
        client.on('close', () => { clearTimeout(timeout); clients.delete(client); });
        client.on('error', () => { clearTimeout(timeout); clients.delete(client); });
        client.on('message', async (event: socket.SocketMessageInfo) => {
          if (handling || settled) return;
          text += new util.TextDecoder().decodeToString(new Uint8Array(event.message));
          if (text.length > 18000) { client.close().catch(() => {}); return; }
          if (!text.includes('\r\n\r\n')) return; handling = true;
          let callback = '';
          try {
            const first = /^GET (\/auth\/callback\?[^ ]+) HTTP\/1\.[01]\r\n/.exec(text);
            if (!first || !new RegExp('\\r\\nHost: 127\\.0\\.0\\.1:' + address.port + '\\r\\n', 'i').test(text)) throw new Error('invalid');
            callback = 'http://127.0.0.1:' + address.port + first[1];
            chatGptCallbackFields(callback, redirectUri, state);
          } catch (_) { callback = ''; }
          const body = callback ? 'Authorization received. Return to AgentGo to finish verification.' : 'Invalid callback. Return to AgentGo and try again.';
          await client.send({ data: 'HTTP/1.1 ' + (callback ? '200 OK' : '400 Bad Request') + '\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: ' + body.length + '\r\nConnection: close\r\n\r\n' + body }).catch(() => {});
          client.close().catch(() => {});
          if (callback && !settled) { settled = true; resolveCallback(callback); }
        });
      });
      server.on('error', () => { close(); });
      timer = setTimeout(() => { close(); }, 300000);
      unsubscribe = cancellation.subscribe(close);
      return { redirectUri, result, close };
    } catch (_) { close(); cancellation.check(); throw new Error(localized($r('app.string.agent_could_not_start_the_local_sign_in_callback_try_489'))); }
  }
}
