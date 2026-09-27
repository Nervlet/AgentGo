import { readFileSync, mkdirSync, chmodSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { MembershipStore } from './store.mjs';
import { HuaweiGateway, HuaweiJwsVerifier } from './huawei.mjs';
import { MembershipService } from './service.mjs';
import { membershipHttp } from './http.mjs';

process.umask(0o077);
function required(key) { const value = process.env[key]?.trim(); if (!value) throw new Error('Missing configuration: ' + key); return value; }
const config = { appId: required('HUAWEI_APP_ID'), clientId: required('HUAWEI_CLIENT_ID'),
  packageName: 'com.nervlet.agentgo', issuerId: required('HUAWEI_IAP_ISSUER_ID'), keyId: required('HUAWEI_IAP_KEY_ID'),
  privateKey: readFileSync(required('HUAWEI_IAP_KEY_FILE'), 'utf8'), environment: required('HUAWEI_IAP_ENVIRONMENT'),
  monthId: required('HUAWEI_PRODUCT_MONTH'), monthlyId: required('HUAWEI_PRODUCT_MONTHLY'),
  annualId: required('HUAWEI_PRODUCT_ANNUAL'), groupId: required('HUAWEI_SUBSCRIPTION_GROUP') };
if (!['NORMAL', 'SANDBOX'].includes(config.environment)) throw new Error('HUAWEI_IAP_ENVIRONMENT must be NORMAL or SANDBOX');
if (new Set([config.monthId, config.monthlyId, config.annualId]).size !== 3) throw new Error('Product IDs must be distinct');
const database = resolve(required('MEMBERSHIP_DATABASE'));
mkdirSync(dirname(database), { recursive: true, mode: 0o700 });
const store = new MembershipStore(database); chmodSync(database, 0o600);
const verifier = new HuaweiJwsVerifier(readFileSync(required('HUAWEI_IAP_ROOT_CA_FILE')));
const service = new MembershipService(store, new HuaweiGateway(config, verifier), config);
const server = membershipHttp(service);
server.listen(Number(process.env.PORT || 8787), process.env.HOST || '127.0.0.1', () => console.info('AgentGo membership service ready'));
for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, () => server.close(() => { store.close(); process.exit(0); }));
