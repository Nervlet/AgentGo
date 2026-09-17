import { ProxyAgent, fetch as proxyFetch } from 'undici';

// Applied before loading the provider SDK. Google uses global fetch; other
// adapters may accept a per-request fetch. Both see the same dispatcher.
export function installProxyTransport(env = process.env) {
  if (!env.AGENTGO_NETWORK_PROXY || !env.HTTPS_PROXY) return () => {};
  const original = globalThis.fetch;
  const agent = new ProxyAgent(env.HTTPS_PROXY);
  globalThis.fetch = (input, init = {}) => {
    const address = new URL(typeof input === 'string' || input instanceof URL ? input : input.url);
    if (['localhost','127.0.0.1','[::1]'].includes(address.hostname)) return original(input, init);
    return proxyFetch(input, { ...init, dispatcher: agent });
  };
  return () => { globalThis.fetch = original; void agent.close(); };
}

export function proxyProviderEnvironment(env = process.env) {
  if (!env.AGENTGO_NETWORK_PROXY) return {};
  return Object.fromEntries(['HTTP_PROXY','HTTPS_PROXY','ALL_PROXY','NO_PROXY','http_proxy','https_proxy','all_proxy','no_proxy'].filter(key=>env[key]).map(key=>[key,env[key]]));
}
