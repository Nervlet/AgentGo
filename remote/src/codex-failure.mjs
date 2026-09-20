// Keep only a status and fixed messages. Never persist upstream bodies, headers,
// account identifiers, URLs or tokens merely to diagnose a provider failure.
export function createCodexFailureTracker() {
  let status=0;
  return {
    reset(){status=0;},
    response(value){status=Number.isInteger(value)&&value>=100&&value<=599?value:0;},
    classify(value){
      const message=typeof value==='string'?value.slice(0,16384):'';
      if(/CREDENTIAL_EXPIRED|Codex 登录已过期|token[_ ]expired|access token.{0,30}expired/i.test(message))
        return {code:'CREDENTIAL_EXPIRED',message:'本次远端任务使用的 Codex 凭据已过期，请从手机重新发起，App 会尝试自动续期'};
      if(status===401)return {code:'AUTH_FAILED',message:'Codex 登录凭据被拒绝（HTTP 401），请在手机重新登录后再试'};
      if(status===403)return {code:'PROVIDER_FORBIDDEN',message:'Codex 拒绝访问（HTTP 403），请检查账号权限、地区与代理节点'};
      if(status===429||/You have hit your ChatGPT usage limit|usage_limit_reached|usage_not_included|rate_limit_exceeded|insufficient_quota/i.test(message))
        return {code:'PROVIDER_RATE_LIMIT',message:'Codex 触发限流或账号用量上限，请稍后重试或检查 ChatGPT 用量'};
      if(status>=500)return {code:'PROVIDER_UNAVAILABLE',message:'Codex 服务暂时不可用（HTTP '+status+'），请稍后重试'};
      if(/context_length_exceeded|maximum context length|context window.{0,30}exceed/i.test(message))
        return {code:'CONTEXT_LIMIT',message:'Codex 上下文超过限制，请压缩上下文或新建会话后继续'};
      if(/fetch failed|network|ECONNRESET|ECONNREFUSED|ETIMEDOUT|ENOTFOUND|EAI_AGAIN|socket|timed? ?out|timeout|TLS|connection (?:closed|reset)|terminated/i.test(message))
        return {code:'NETWORK_ERROR',message:'Codex 网络连接中断或超时，请检查远端代理后重试'};
      return {code:'PROVIDER_ERROR',message:'Codex 请求失败'+(status>=400?'（HTTP '+status+'）':'')+'，原因未能确认；请稍后重试'};
    }
  };
}
