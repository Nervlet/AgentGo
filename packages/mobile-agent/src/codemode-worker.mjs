import { ready } from './codemode-worker-port.mjs';
ready.then(() => import('@earendil-works/pi-codemode/worker'));
