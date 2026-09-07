// Legacy data fixture for migration and persistence tests; never shipped in the app.
import { newTask, addTool, workspaceKey, migrateProjects, PersistedWorkbench, TaskSession, ProjectWorkspace, ToolSession } from '../../entry/src/main/ets/model/WorkbenchModels';
import { HostProfile } from '../../entry/src/main/ets/model/HostProfile';

/** Returns local sample output only. It never opens SSH or executes a command. */
export function runDemoCommand(command: string, directory: string): string {
  const value: string = command.trim();
  if (value === 'clear') {
    return '';
  }
  if (value === 'pwd') {
    return directory;
  }
  if (value === 'git status' || value === 'git status --short') {
    return ' M src/auth/callback.ts\n A tests/auth-redirect.test.ts';
  }
  if (value === 'npm test' || value === 'npm test -- auth-redirect') {
    return '演示输出 · auth-redirect\n✓ 登录后恢复来源页面\n✓ 拦截站外重定向\n\n2 tests passed（示例，未在远程执行）';
  }
  if (value === 'ls' || value === 'ls -la') {
    return 'src/   tests/   package.json   README.md';
  }
  if (value === 'git log' || value === 'git log --oneline') {
    return 'a87bc92 fix: restore login redirect\n613ad04 test: add auth callback coverage\nf205b8e feat: add sign-in flow';
  }
  if (value === 'whoami') {
    return 'hanbing（演示）';
  }
  return '当前为演示终端，命令未执行。可输入 pwd、ls、git status 或 npm test 查看示例输出。';
}

export function demoWorkbench(): PersistedWorkbench {
  const host: HostProfile = {
    id: 'demo-mac-mini', name: 'mac-mini', hostname: 'mac-mini.local',
    port: 22, username: 'hanbing', authentication: 'privateKey', isDemo: true
  };
  const directory: string = '~/projects/nervlet-web';
  const authTask: TaskSession = newTask(host, '修复登录后的重定向', 'Nervlet Web', directory);
  authTask.id = 'demo-auth';
  authTask.status = 'waiting';
  authTask.approval = 'pending';
  authTask.messages = [
    {
      id: 'demo-auth-user', role: 'user', time: '10:24',
      text: '登录成功后总是跳回首页，帮我修复，让用户回到登录前访问的页面。'
    },
    {
      id: 'demo-auth-assistant', role: 'assistant', time: '10:25',
      text: '已定位到登录回调丢失了来源路径。我调整了重定向逻辑，并补充了站内路径校验和回归测试。\n\n接下来运行测试，确认登录后能回到原页面。'
    }
  ];
  const secondTask: TaskSession = newTask(host, '梳理项目结构', 'Nervlet Web', directory);
  secondTask.id = 'demo-structure';
  secondTask.status = 'completed';
  secondTask.messages = [
    { id: 'demo-structure-user', role: 'user', time: '09:40', text: '帮我看看这个项目的目录结构。' },
    {
      id: 'demo-structure-assistant', role: 'assistant', time: '09:41',
      text: 'src/auth 负责登录流程，src/pages 存放页面，tests 存放回归测试。你可以打开文件树继续浏览。'
    }
  ];
  let workspace: ProjectWorkspace = {
    id: workspaceKey(host.id, directory), hostId: host.id, directory: directory,
    tabs: [], activeTabId: ''
  };
  workspace = addTool(workspace, 'diff');
  workspace = addTool(workspace, 'terminal');
  workspace = addTool(workspace, 'terminal');
  workspace = addTool(workspace, 'git');
  workspace = addTool(workspace, 'tree');
  workspace.tabs.forEach((tab: ToolSession) => {
    if (tab.kind === 'terminal') {
      tab.output = `演示终端 · hanbing@mac-mini\n${directory}\n\n$ git status --short\n${runDemoCommand('git status --short', directory)}\n\n工作区已就绪（本地演示）。`;
    }
  });
  workspace.activeTabId = workspace.tabs[0].id;
  return migrateProjects({
    version: 1, hosts: [host], projects: [], tasks: [authTask, secondTask],
    workspaces: [workspace], selectedTaskId: authTask.id
  });
}
