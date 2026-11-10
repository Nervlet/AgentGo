import { localized } from '../../shared/i18n/Localization';
import { linuxQuote, linuxDirectory, LINUX_WORKSPACE_ENV } from './LinuxSandboxModels';

export function terminalRecord(token: string): string {
  if (!/^[a-zA-Z0-9-]{1,80}$/.test(token)) throw new Error(localized($r('app.string.workspace_invalid_terminal_identifier')));
  return '/run/agentgo-terminals/' + token;
}
function terminalDevice(slot: number): string {
  if (!Number.isInteger(slot) || slot < 0 || slot >= 8) throw new Error(localized($r('app.string.workspace_invalid_terminal_number')));
  return '/dev/hvc' + slot;
}
export function terminalResizeCommand(slot: number, columns: number, rows: number): string {
  if (!Number.isInteger(columns) || columns < 2 || columns > 1000 || !Number.isInteger(rows) || rows < 1 || rows > 1000) throw new Error(localized($r('app.string.workspace_invalid_terminal_dimensions')));
  return 'stty cols ' + columns + ' rows ' + rows + ' <' + terminalDevice(slot);
}
export function terminalStartCommand(token: string, slot: number, directory: string, columns: number, rows: number): string {
  const record = terminalRecord(token);
  const tty = terminalDevice(slot);
  const cwd = linuxQuote(linuxDirectory(directory));
  const geometry = terminalResizeCommand(slot, columns, rows);
  const body = 'exec <' + tty + ' >' + tty + ' 2>&1\n' +
    'cat /proc/$$/stat >' + record + '/birth\nprintf "%s" "$$" >' + record + '/pid\n' +
    'stty sane\n' + geometry + '\n' + LINUX_WORKSPACE_ENV + 'export TERM=xterm-256color LANG=C.UTF-8\n' +
    '(cd ' + cwd + ' && /bin/sh -i)\ncode=$?\nprintf "%s" "$code" >' + record + '/exit\nwhile :; do sleep 3600; done\n';
  return 'test -c ' + tty + ' && test -d ' + cwd + ' || exit 1\nmkdir -p /run/agentgo-terminals\nmkdir ' + record + ' || exit 1\n' +
    'setsid /bin/sh -c ' + linuxQuote(body) + ' </dev/null >/dev/null 2>&1 &\n';
}
export function terminalStopCommand(token: string): string {
  const record = terminalRecord(token);
  // Do not release a console while its launch is still pending. A live session ID
  // remains reserved even if its leader exits, so its remaining jobs are stoppable.
  return 'test -d ' + record + ' || exit 0\n' +
    'test -s ' + record + '/pid && test -s ' + record + '/birth || exit 1\nsid=$(cat ' + record + '/pid)\n' +
    'case "$sid" in ""|*[!0-9]*) exit 1;; esac\n' +
    'birth=$(awk \'{print $22}\' ' + record + '/birth)\ncurrent=$(awk \'{print $22}\' /proc/"$sid"/stat 2>/dev/null)\n' +
    '[ -n "$birth" ] && { [ -z "$current" ] || [ "$birth" = "$current" ]; } || exit 1\n' +
    'for pass in 1 2 3; do\nremaining=0\nfor proc in /proc/[0-9]*/stat; do\nline=$(cat "$proc" 2>/dev/null) || continue\n' +
    'rest=${line##*) }; set -- $rest\n[ "$4" = "$sid" ] && [ "$1" != Z ] || continue\n' +
    'pid=${proc#/proc/}; pid=${pid%/stat}; kill -KILL "$pid" 2>/dev/null || :\nremaining=1\ndone\n' +
    'if [ "$remaining" = 0 ]; then rm -rf ' + record + '; exit 0; fi\nsleep 0.05\ndone\nexit 1';
}
export function terminalStatusCommand(tokens: string[]): string {
  return tokens.map((token: string): string => {
    const record = terminalRecord(token);
    return 'if test -r ' + record + '/exit || { test -s ' + record + '/pid && ! kill -0 "$(cat ' + record + '/pid)" 2>/dev/null; }; then printf "%s\\n" ' + linuxQuote(token) + '; fi';
  }).join('\n');
}
