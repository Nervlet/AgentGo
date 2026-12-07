import { CAPABILITY_DEFINITIONS, CapabilityDefinition } from './CapabilityDefinitions';
import { AppToolArgs } from '../agent/local/LocalAgentProtocol';
import { CODEX_SERVICE_AVAILABLE } from '../agent/AgentProviderPolicy';
interface ToolGroup { id: string; description: string; keywords: string; }
interface DiscoveredTool { name: string; description: string; }
const GROUPS: ToolGroup[] = [
  {id:'files',description:'Read, write, edit, list, and search phone-workspace files',keywords:'file files filesystem local workspace read write edit search 手机 文件 文件夹 工作区 读取 写入 编辑 搜索'},
  {id:'mcp',description:'Configure MCP services and discover external tools',keywords:'mcp external tools 外部工具 外部服务'},
  {id:'sessions',description:'Create, read, rename, archive, pin, stop, and manage sessions',keywords:'session conversation chat 会话 对话 归档 置顶 标题 命名 pin archive'},
  {id:'projects',description:'Query machines and register or create projects',keywords:'host machine project ssh 机器 主机 项目 目录'},
  {id:'models',description:'Query model services and select session models',keywords:'model provider 模型 服务 供应商'},
  {id:'plugins',description:'Manage built-in features: network acceleration (proxy subscriptions, nodes, connectivity tests), web access, browser use, and automatic naming',keywords:'plugin proxy mihomo network browser 插件 代理 订阅 网络 节点 网页 浏览器'},
  {id:'instructions',description:'Read and edit machine-level AGENTS.md',keywords:'agents.md agents md instructions 指令 规则 提示词'},
  {id:'settings',description:'Configure appearance, theme, fonts, terminal text, and zoom',keywords:'settings appearance theme font 设置 外观 主题 字体 字号 终端'}
];
export function discoverTools(args: AppToolArgs): string {
  const query=(args.query??'').trim().toLowerCase();
  const selected=GROUPS.filter((group: ToolGroup): boolean => args.group ? group.id===args.group :
    !!query && group.keywords.split(' ').some((word: string): boolean => query.includes(word) || word.includes(query))).slice(0,2);
  const tools=CAPABILITY_DEFINITIONS.filter((tool: CapabilityDefinition): boolean =>
    (CODEX_SERVICE_AVAILABLE || tool.name !== 'set_model_account_hosts') && selected.some((group: ToolGroup): boolean => group.id===tool.group));
  return JSON.stringify({groups:GROUPS.map((group: ToolGroup): DiscoveredTool => ({name:group.id,description:group.description})),
    matchedGroups:selected.map((group: ToolGroup): string => group.id),toolNames:tools.map((tool: CapabilityDefinition): string => tool.name),
    tools:tools.map((tool: CapabilityDefinition): DiscoveredTool => ({name:tool.name,
      description:!CODEX_SERVICE_AVAILABLE && tool.name === 'configure_model_account' ?
        'Configure an available API-key model service. Use a credential reference or the native secure form.' : tool.description})),
    message:tools.length>0?'Tool catalog found. Inspect parameters with tool_search inside Codemode, then invoke tools.name.':'Select a group or supply relevant Chinese or English query keywords.'});
}
