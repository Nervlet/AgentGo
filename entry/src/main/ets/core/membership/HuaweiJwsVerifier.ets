import { localized } from '../../shared/i18n/Localization';
import { cert } from '@kit.DeviceCertificateKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { MembershipVerifier, MembershipFailure } from './MembershipModels';

interface JwsHeader { alg: string; typ: string; x5c: string[]; crit?: string[]; }
/** ES256 uses fixed-width JOSE r||s; CryptoFramework expects ASN.1 DER. */
export function joseToDer(signature: Uint8Array): Uint8Array {
  if (signature.length !== 64) throw new Error(localized($r('app.string.settings_core_invalid_es256_signature_length_189')));
  const integers: number[][] = [];
  for (let offset = 0; offset < 64; offset += 32) {
    let first = offset;
    while (first < offset + 31 && signature[first] === 0) first++;
    const bytes: number[] = [];
    if (signature[first] >= 128) bytes.push(0);
    for (let index = first; index < offset + 32; index++) bytes.push(signature[index]);
    integers.push([2, bytes.length, ...bytes]);
  }
  const body = [...integers[0], ...integers[1]];
  return new Uint8Array([48, body.length, ...body]);
}
export class HuaweiJwsVerifier implements MembershipVerifier {
  private root: Uint8Array;
  constructor(root: Uint8Array) { this.root = root; }
  private decode(value: string): Uint8Array {
    const padded = value.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - value.length % 4) % 4);
    return new util.Base64Helper().decodeSync(padded);
  }
  async verify(jws: string): Promise<string> {
    try {
      if (typeof jws !== 'string' || jws.length > 100000) throw new Error('Invalid JWS');
      const parts = jws.split('.');
      if (parts.length !== 3 || !parts.every((part: string): boolean => /^[A-Za-z0-9_-]+$/.test(part))) throw new Error('Invalid JWS');
      const header = JSON.parse(new util.TextDecoder().decodeToString(this.decode(parts[0]))) as JwsHeader;
      if (header.alg !== 'ES256' || header.typ !== 'JWT' || header.crit !== undefined || !Array.isArray(header.x5c) || header.x5c.length !== 3) throw new Error('Invalid header');
      const encoded = header.x5c.map((value: string): Uint8Array => new util.Base64Helper().decodeSync(value));
      if (encoded[2].length !== this.root.length || !encoded[2].every((value: number, index: number): boolean => value === this.root[index])) throw new Error('Untrusted root');
      const chain: cert.X509Cert[] = [];
      for (const data of encoded) chain.push(await cert.createX509Cert({ data, encodingFormat: cert.EncodingFormat.FORMAT_DER }));
      const date = new Date().toISOString().replace(/[-:]/g, '').replace('T', '').slice(0, 14) + 'Z';
      for (const certificate of chain) certificate.checkValidityWithDate(date);
      if (chain[0].getBasicConstraints() !== -1 || chain[1].getBasicConstraints() < 0) throw new Error('Invalid certificate role');
      const root = await cert.createX509Cert({ data: this.root, encodingFormat: cert.EncodingFormat.FORMAT_DER });
      // Explicit trust anchor; no system/user CAs or network-discovered roots are used.
      await cert.createX509CertChain(chain.slice(0, 2)).validate({ date, trustAnchors: [{ CACert: root }],
        keyUsage: [cert.KeyUsageType.KEYUSAGE_DIGITAL_SIGNATURE] });
      const oids = chain[0].getExtensionsObject().getOidList(cert.ExtensionOidType.EXTENSION_OID_TYPE_UNCRITICAL).data;
      if (!oids.some((oid: Uint8Array): boolean => new util.TextDecoder().decodeToString(oid).replace(/\u0000+$/, '') === '1.3.6.1.4.1.2011.2.415.1.1')) throw new Error('Not an IAP certificate');
      // Import the encoded key into CryptoFramework; certificate-native key handles are not interchangeable.
      const keyPair = await cryptoFramework.createAsyKeyGenerator('ECC256').convertKey(chain[0].getPublicKey().getEncoded(), null);
      const verify = cryptoFramework.createVerify('ECC256|SHA256');
      await verify.init(keyPair.pubKey);
      if (!await verify.verify({ data: new util.TextEncoder().encodeInto(parts[0] + '.' + parts[1]) },
        { data: joseToDer(this.decode(parts[2])) })) throw new Error('Bad signature');
      return new util.TextDecoder().decodeToString(this.decode(parts[1]));
    } catch (_) { throw new MembershipFailure('INVALID_SIGNATURE', localized($r('app.string.settings_core_huawei_order_signature_verification_failed_restore_purchases_190'))); }
  }
}
