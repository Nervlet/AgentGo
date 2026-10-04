import { CAPABILITY_DEFINITIONS, CapabilityDefinition } from './CapabilityDefinitions';
import { AppToolArgs } from '../agent/local/LocalAgentProtocol';
interface ToolGroup { id: string; description: string; keywords: string; }
interface DiscoveredTool { name: string; description: string; }
const GROUPS: ToolGroup[] = [
  {id:'files',description:'手机工作区文件的读取、写入、编辑、目录和搜索',keywords:'file files filesystem local workspace read write edit search 手机 文件 文件夹 工作区 读取 写入 编辑 搜索'},
  {id:'mcp',description:'MCP 服务配置与外部工具发现',keywords:'mcp external tools 外部工具 外部服务'},
  {id:'sessions',description:'创建空会话、阅读、重命名、归档、置顶、停止会话',keywords:'session conversation chat 会话 对话 归档 置顶 标题 命名 pin archive'},
  {id:'projects',description:'查询机器、登记项目、创建项目',keywords:'host machine project ssh 机器 主机 项目 目录'},
  {id:'models',description:'查询已配置模型服务、切换会话模型',keywords:'model provider 模型 服务 供应商'},
  {id:'plugins',description:'插件开关、代理、订阅、节点、连通测试',keywords:'plugin proxy mihomo network 插件 代理 订阅 网络 节点'},
  {id:'instructions',description:'读取和修改机器级 AGENTS.md',keywords:'agents.md agents md instructions 指令 规则 提示词'},
  {id:'settings',description:'外观、主题、字体大小、终端字号',keywords:'settings appearance theme font 设置 外观 主题 字体 字号 终端'}
];
export function discoverTools(args: AppToolArgs): string {
  const query=(args.query??'').trim().toLowerCase();
  const selected=GROUPS.filter((group: ToolGroup): boolean => args.group ? group.id===args.group :
    !!query && group.keywords.split(' ').some((word: string): boolean => query.includes(word) || word.includes(query))).slice(0,2);
  const tools=CAPABILITY_DEFINITIONS.filter((tool: CapabilityDefinition): boolean => selected.some((group: ToolGroup): boolean => group.id===tool.group));
  return JSON.stringify({groups:GROUPS.map((group: ToolGroup): DiscoveredTool => ({name:group.id,description:group.description})),
    matchedGroups:selected.map((group: ToolGroup): string => group.id),toolNames:tools.map((tool: CapabilityDefinition): string => tool.name),
    tools:tools.map((tool: CapabilityDefinition): DiscoveredTool => ({name:tool.name,description:tool.description})),
    message:tools.length>0?'已找到工具目录。在 Codemode 中用 tool_search 查询参数，再通过 tools.name 调用。':'请用 group 选择工具组，或提供相关中英文关键词。'});
}
