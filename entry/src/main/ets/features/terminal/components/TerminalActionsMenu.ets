import { TerminalRuntime } from '../../../core/workspace/TerminalRuntime';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ActionLabel } from '../../../shared/components/ActionLabel';

@Builder
function terminalMenuLabel(label: string, icon: string) {
  ActionLabel({ label: label, icon: icon, textSize: 16, iconSize: 18 }).height(44)
}

/** Shared by workbench tabs and the standalone connection's status label. */
@Builder
export function TerminalActionsMenu(sessionId: string, hostName: string, directory: string, host?: HostProfile) {
  Menu() {
    MenuItem({ content: hostName + ' · ' + directory }).enabled(false)
    MenuItem(terminalMenuLabel('中断 Ctrl+C', 'close')).accessibilityText('中断 Ctrl+C').enabled(TerminalRuntime.manager(host).state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager(host).write(sessionId, '\x03'); })
    MenuItem(terminalMenuLabel('补全 Tab', 'chevron-right')).accessibilityText('补全 Tab').enabled(TerminalRuntime.manager(host).state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager(host).write(sessionId, '\t'); })
    MenuItem(terminalMenuLabel('退出输入 Esc', 'exit')).accessibilityText('退出输入 Esc').enabled(TerminalRuntime.manager(host).state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager(host).write(sessionId, '\x1b'); })
    MenuItem(terminalMenuLabel('上一条命令 ↑', 'chevron-up')).accessibilityText('上一条命令 ↑').enabled(TerminalRuntime.manager(host).state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager(host).write(sessionId, '\x1b[A'); })
    MenuItem(terminalMenuLabel('下一条命令 ↓', 'chevron-down')).accessibilityText('下一条命令 ↓').enabled(TerminalRuntime.manager(host).state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager(host).write(sessionId, '\x1b[B'); })
    MenuItem(terminalMenuLabel('断开连接', 'exit')).accessibilityText('断开连接').enabled(TerminalRuntime.manager(host).state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager(host).disconnect(sessionId); })
  }
}
