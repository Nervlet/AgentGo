export const BUILTIN_PLUGINS = Object.freeze([
  Object.freeze({ id: 'nervlet-approval', name: '执行确认', version: '1.0.0', description: '在命令和文件写入执行前等待手机确认', enabled: true }),
  Object.freeze({ id: 'nervlet-context', name: '项目上下文', version: '1.0.0', description: '读取所选项目的 AGENTS.md，不加载第三方扩展', enabled: true })
]);
export function approvalExtension(requestApproval) {
  return {
    name: 'nervlet-approval',
    factory(pi) {
      pi.on('tool_call', async event => {
        if (['read','grep','find','ls'].includes(event.toolName)) return;
        const decision = await requestApproval({ toolCallId: event.toolCallId, toolName: event.toolName, input: event.input });
        if (decision !== 'allow') return { block: true, reason: '用户拒绝或已停止此操作', terminate: true };
      });
    }
  };
}
