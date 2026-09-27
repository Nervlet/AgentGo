import { createServer } from 'node:http';
import { MembershipError, requireValue } from './store.mjs';

async function body(request) {
  requireValue((request.headers['content-type'] || '').startsWith('application/json'), 'CONTENT_TYPE', '需要 JSON 请求', 415);
  const chunks = []; let size = 0;
  for await (const chunk of request) {
    size += chunk.length; requireValue(size <= 128 * 1024, 'TOO_LARGE', '请求过大', 413); chunks.push(chunk);
  }
  try { const value = JSON.parse(Buffer.concat(chunks).toString());
    requireValue(value && typeof value === 'object' && !Array.isArray(value), 'INVALID_REQUEST', '请求格式无效'); return value;
  } catch (error) { if (error instanceof MembershipError) throw error; throw new MembershipError('INVALID_REQUEST', '请求格式无效'); }
}
export function membershipHttp(service) {
  const rates = new Map();
  const server = createServer(async (request, response) => {
    response.setHeader('content-type', 'application/json; charset=utf-8');
    response.setHeader('cache-control', 'no-store'); response.setHeader('x-content-type-options', 'nosniff');
    try {
      const now = Date.now(), ip = request.socket.remoteAddress;
      if (rates.size > 2000) for (const [key, value] of rates) if (value.until < now) rates.delete(key);
      const rate = rates.get(ip) || { until: now + 60_000, count: 0 };
      if (rate.until < now) { rate.until = now + 60_000; rate.count = 0; }
      requireValue(++rate.count <= 120 && rates.size <= 2000, 'RATE_LIMIT', '操作太频繁，请稍后重试', 429); rates.set(ip, rate);
      const path = new URL(request.url, 'http://localhost').pathname;
      let result;
      if (request.method === 'GET' && path === '/health') result = { ok: true };
      else if (request.method === 'GET' && path === '/v1/plans') result = { plans: service.plans, groupId: service.config.groupId };
      else if (request.method === 'POST' && path === '/v1/login/challenge') { await body(request); result = service.store.challenge(); }
      else if (request.method === 'POST' && path === '/v1/login/huawei') {
        const input = await body(request); result = await service.login(input.challengeId, input.idToken);
      } else if (request.method === 'POST' && path === '/v1/notifications/huawei') {
        const input = await body(request); await service.notification(input.jwsNotification); result = { ok: true };
      } else {
        const token = /^Bearer ([A-Za-z0-9_-]+)$/.exec(request.headers.authorization || '')?.[1];
        const userId = service.store.authenticate(token);
        if (request.method === 'GET' && path === '/v1/membership') result = await service.snapshot(userId);
        else if (request.method === 'POST' && path === '/v1/trial') { await body(request); result = await service.trial(userId); }
        else if (request.method === 'POST' && path === '/v1/purchases') { const input = await body(request); result = await service.receipt(userId, input.purchaseData); }
        else if (request.method === 'POST' && path === '/v1/logout') { await body(request); service.store.logout(token); result = { ok: true }; }
        else throw new MembershipError('NOT_FOUND', '接口不存在', 404);
      }
      response.end(JSON.stringify(result));
    } catch (error) {
      response.statusCode = error instanceof MembershipError ? error.status : 503;
      response.end(JSON.stringify({ code: error instanceof MembershipError ? error.code : 'UNAVAILABLE',
        message: error instanceof MembershipError ? error.message : '会员服务暂时不可用，请稍后重试' }));
    }
  });
  server.requestTimeout = 30_000; server.headersTimeout = 10_000; server.maxRequestsPerSocket = 100;
  return server;
}
