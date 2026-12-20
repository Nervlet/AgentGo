import { localized } from '../../../shared/i18n/Localization';
import { TerminalRuntime } from '../../../core/workspace/TerminalRuntime';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ActionLabel } from '../../../shared/components/ActionLabel';

@Builder
function terminalMenuLabel(label: string, icon: string) {
  ActionLabel({ label: label, icon: icon, textSize: 16, iconSize: 18 }).constraintSize({ minHeight: 44 })
}

/** Shared by workbench tabs and the standalone connection's status label. */
@Builder
export function TerminalActionItems(sessionId: string, hostName: string, directory: string, host?: HostProfile) {
    MenuItem({ content: hostName + ' · ' + directory }).enabled(false)
    MenuItem(terminalMenuLabel(localized($r('app.string.workspace_interrupt_ctrl_c')), 'close')).accessibilityText($r('app.string.workspace_interrupt_ctrl_c')).enabled(TerminalRuntime.manager().state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager().write(sessionId, '\x03'); })
    MenuItem(terminalMenuLabel(localized($r('app.string.workspace_complete_tab')), 'chevron-right')).accessibilityText($r('app.string.workspace_complete_tab')).enabled(TerminalRuntime.manager().state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager().write(sessionId, '\t'); })
    MenuItem(terminalMenuLabel(localized($r('app.string.workspace_cancel_input_esc')), 'exit')).accessibilityText($r('app.string.workspace_cancel_input_esc')).enabled(TerminalRuntime.manager().state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager().write(sessionId, '\x1b'); })
    MenuItem(terminalMenuLabel(localized($r('app.string.workspace_previous_command')), 'chevron-up')).accessibilityText($r('app.string.workspace_previous_command')).enabled(TerminalRuntime.manager().state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager().write(sessionId, '\x1b[A'); })
    MenuItem(terminalMenuLabel(localized($r('app.string.workspace_next_command')), 'chevron-down')).accessibilityText($r('app.string.workspace_next_command')).enabled(TerminalRuntime.manager().state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager().write(sessionId, '\x1b[B'); })
}

@Builder
export function TerminalActionsMenu(sessionId: string, hostName: string, directory: string, host?: HostProfile) {
  Menu() {
    TerminalActionItems(sessionId, hostName, directory, host)
    MenuItem(terminalMenuLabel(localized($r('app.string.workspace_disconnect')), 'exit')).accessibilityText($r('app.string.workspace_disconnect')).enabled(TerminalRuntime.manager().state(sessionId).phase === 'ready')
      .onClick(() => { TerminalRuntime.manager().disconnect(sessionId); })
  }
}
