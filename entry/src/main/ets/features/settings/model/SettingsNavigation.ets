export type SettingsPageRoute = 'membership' | 'overview' | 'connections' | 'host' | 'credentials' | 'accounts' | 'agents' | 'mcp' | 'task-cards' | 'pets' | 'plugins' | 'plugin-proxy' | 'terminal' | 'feedback' | 'about';
export type SettingsCategory = 'membership' | 'connections' | 'credentials' | 'accounts' | 'agents' | 'mcp' | 'task-cards' | 'pets' | 'plugins' | 'terminal' | 'feedback' | 'about';

export function settingsUseSplit(width: number): boolean {
  return Number.isFinite(width) && width >= 600;
}

export function settingsSidebarWidth(width: number): number {
  return settingsUseSplit(width) ? Math.max(176, Math.min(208, Math.round(width * 0.20))) : 0;
}

export function settingsCategory(pages: SettingsPageRoute[]): SettingsCategory {
  const page = pages[pages.length - 1];
  if (page === 'plugin-proxy') return 'plugins';
  if (page === 'membership' || page === 'accounts' || page === 'agents' || page === 'mcp' || page === 'task-cards' || page === 'pets' || page === 'plugins' || page === 'credentials' || page === 'terminal' || page === 'feedback' || page === 'about') return page;
  return 'connections';
}

/** A wide overview selects its first category; resizing an editor never changes its route. */
export function adaptSettingsPages(pages: SettingsPageRoute[], width: number): SettingsPageRoute[] {
  return settingsUseSplit(width) && pages[pages.length - 1] === 'overview' ? pages.concat(['connections']) : pages;
}

export function selectSettingsCategory(pages: SettingsPageRoute[], category: SettingsCategory): SettingsPageRoute[] {
  if (pages.length > 0 && pages[pages.length - 1] !== 'overview' && settingsCategory(pages) === category) return pages;
  return ['overview', category];
}

export function settingsRootDetail(pages: SettingsPageRoute[]): boolean {
  const page = pages[pages.length - 1];
  return (page === 'membership' || page === 'connections' || page === 'credentials' || page === 'accounts' || page === 'agents' || page === 'mcp' || page === 'task-cards' || page === 'pets' || page === 'plugins' || page === 'terminal' || page === 'feedback' || page === 'about') && (pages.length === 1 || pages[pages.length - 2] === 'overview');
}

// Page navigation is independent from temporary workbench overlays.
export function openSettingsPage(pages: SettingsPageRoute[], target: SettingsPageRoute): SettingsPageRoute[] {
  const existing = pages.indexOf(target);
  return existing < 0 ? pages.concat([target]) : pages.slice(0, existing + 1);
}

export function backSettingsPage(pages: SettingsPageRoute[], width: number = 0): SettingsPageRoute[] {
  if (settingsUseSplit(width) && settingsRootDetail(pages)) return [];
  return pages.slice(0, -1);
}

export interface SettingsNavigationItem {
  category: SettingsCategory;
  icon: string;
  title: string;
  description: string;
}
export interface SettingsNavigationGroup {
  title: string;
  items: SettingsNavigationItem[];
}
export const SETTINGS_GROUPS: SettingsNavigationGroup[] = [
  { title: '个人', items: [{ category: 'membership', icon: 'shield', title: '账号与会员', description: '华为账号、免费试用与订阅' }] },
  { title: '连接', items: [
    { category: 'connections', icon: 'server', title: 'SSH 连接', description: '远程机器与连接方式' },
    { category: 'credentials', icon: 'shield', title: '密钥与密码', description: '安全保存和复用 SSH 登录凭据' }
  ] },
  { title: 'Agent', items: [
    { category: 'accounts', icon: 'agent', title: '模型服务', description: 'API Key 与 ChatGPT 账号授权' },
    { category: 'agents', icon: 'file', title: 'AGENTS.md', description: '管理本机和 SSH 机器的通用指令' },
    { category: 'mcp', icon: 'settings', title: 'MCP 服务', description: '连接外部工具，按需发现和调用' },
    { category: 'plugins', icon: 'settings', title: '插件', description: '网络代理与可选扩展' }
  ] },
  { title: '通用', items: [
    { category: 'terminal', icon: 'palette', title: 'App 外观', description: '主题、界面缩放与终端字体' },
    { category: 'task-cards', icon: 'layout', title: '任务卡片', description: '在桌面查看会话进展' },
    { category: 'pets', icon: 'agent', title: 'Pets', description: '陪伴任务的小伙伴' }
  ] },
  { title: '帮助与支持', items: [
    { category: 'feedback', icon: 'chat', title: '反馈与投诉', description: '问题反馈、投诉举报与个人信息请求' }
  ] }
];
