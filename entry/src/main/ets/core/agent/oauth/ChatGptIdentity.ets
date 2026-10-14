import { localized } from '../../../shared/i18n/Localization';
export interface OpenAIJwk { kty: string; kid: string; use?: string; alg?: string; n: string; e: string; }
export interface OpenAIJwtHeader { alg: string; kid: string; }
export interface OpenAIClaims { iss: string; aud: string | string[]; azp?: string; exp: number; iat?: number; nbf?: number; nonce?: string; sub: string; }
export function validateChatGptClaims(claims: OpenAIClaims, clientId: string, nonce: string | undefined, now: number): void {
  const audience: string[] = typeof claims.aud === 'string' ? [claims.aud] : claims.aud;
  if (claims.iss !== 'https://auth.openai.com' || !Array.isArray(audience) || !audience.includes(clientId) ||
    (audience.length > 1 && claims.azp !== clientId) || (claims.azp !== undefined && claims.azp !== clientId) ||
    !Number.isSafeInteger(claims.exp) || claims.exp * 1000 <= now ||
    (claims.nbf !== undefined && (!Number.isFinite(claims.nbf) || claims.nbf * 1000 > now + 30000)) ||
    (claims.iat !== undefined && (!Number.isFinite(claims.iat) || claims.iat * 1000 > now + 30000)) ||
    (nonce !== undefined && claims.nonce !== nonce) || typeof claims.sub !== 'string' || !claims.sub || claims.sub.length > 256 || /[\u0000-\u0020]/.test(claims.sub))
    throw new Error(localized($r('app.string.agent_chatgpt_identity_verification_failed_sign_in_again_439')));
}
function der(tag: number, bytes: number[]): number[] {
  const size = bytes.length;
  return [tag].concat(size < 128 ? [size] : size < 256 ? [129, size] : [130, size >> 8, size & 255], bytes);
}
function integer(bytes: Uint8Array): number[] {
  const value = Array.from(bytes); while (value.length > 1 && value[0] === 0) value.shift();
  if (value[0] & 128) value.unshift(0); return der(2, value);
}
/** Encode the JWKS RSA key as a standard SubjectPublicKeyInfo for CryptoFramework. */
export function rsaSpki(modulus: Uint8Array, exponent: Uint8Array): Uint8Array {
  if (![256, 384, 512].includes(modulus.length) || !exponent.length || exponent.length > 8) throw new Error(localized($r('app.string.agent_invalid_openai_public_key_440')));
  const rsa = der(48, integer(modulus).concat(integer(exponent)));
  return new Uint8Array(der(48, [48,13,6,9,42,134,72,134,247,13,1,1,1,5,0].concat(der(3, [0].concat(rsa)))));
}
