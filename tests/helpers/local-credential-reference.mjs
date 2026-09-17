import { loadEts } from './ets-loader.mjs';
export const referenceUtil = { Base64Helper: class { encodeToStringSync(v) { return Buffer.from(v).toString('base64'); } }, TextEncoder: class { encodeInto(v) { return new TextEncoder().encode(v); } } };
export const credentialReference = loadEts('entry/src/main/ets/core/agent/local/LocalCredentialReference.ets', { '@kit.ArkTS': { util: referenceUtil } });
