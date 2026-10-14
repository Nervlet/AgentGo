import { localized } from '../../shared/i18n/Localization';
import { LinuxJob, linuxQuote, LINUX_WORKSPACE_ENV } from './LinuxSandboxModels';
export function linuxJobDirectory(id: string): string {
  if (!/^[0-9a-f-]{36}$/.test(id)) throw new Error(localized($r('app.string.workspace_invalid_local_task_id')));
  return '/var/lib/agentgo/jobs/' + id;
}
/** An atomic guest directory is a second deduplication guard. The output consumer drains after its cap. */
export function linuxStartCommand(job: LinuxJob): string {
  const directory = linuxJobDirectory(job.id);
  const command = LINUX_WORKSPACE_ENV + 'cd ' + linuxQuote(job.cwd) + ' && exec /bin/sh -c ' + linuxQuote(job.command);
  const body = '(/bin/sh -c ' + linuxQuote(command) +
    '; result=$?; printf "%s\\n" "$result" > ' + directory + '/exit.pending) 2>&1 | ' +
    '(head -c 1048576; cat > /dev/null) > ' + directory + '/output';
  // The watchdog and supervisor live outside the command group, so pipelines and
  // children that ignore TERM cannot outlive its deadline or keep output open.
  const watchdog = 'sleep ' + job.timeoutSeconds + '\nprintf 1 > ' + directory + '/timed-out\n' +
    'pid=$(cat ' + directory + '/pid)\n' + stopGroup();
  const runner = 'cat /proc/sys/kernel/random/boot_id > ' + directory + '/boot\nprintf "%s\\n" "$$" > ' + directory + '/runner\n' +
    'setsid /bin/sh -c ' + linuxQuote(body) + ' </dev/null &\npid=$!\nprintf "%s\\n" "$pid" > ' + directory + '/pid\n' +
    'setsid /bin/sh -c ' + linuxQuote(watchdog) + ' </dev/null &\nwatchdog=$!\nprintf "%s\\n" "$watchdog" > ' + directory + '/watchdog\n' +
    'wait "$pid"; result=$?\n' +
    'if test -f ' + directory + '/timed-out; then wait "$watchdog" 2>/dev/null; result=124; else\n' +
    'kill -TERM -- -"$watchdog" 2>/dev/null || kill -TERM "$watchdog" 2>/dev/null || true\nwait "$watchdog" 2>/dev/null\n' +
    'if kill -0 -- -"$pid" 2>/dev/null; then ' + stopGroup() + '\nfi\n' +
    'if test -f ' + directory + '/exit.pending; then result=$(cat ' + directory + '/exit.pending); fi\nfi\n' +
    'printf "%s\\n" "$result" > ' + directory + '/exit.next\nmv ' + directory + '/exit.next ' + directory + '/exit';
  return 'mkdir -p /var/lib/agentgo/jobs\n' +
    'if ! mkdir ' + directory + ' 2>/dev/null; then test -d ' + directory + '; exit $?; fi\n' +
    'setsid /bin/sh -c ' + linuxQuote(runner) + ' </dev/null >/dev/null 2>&1 &\n' +
    'n=0; while test "$n" -lt 50; do test -f ' + directory + '/pid && exit 0; sleep 0.1; n=$((n+1)); done; exit 45';
}
export function linuxReadCommand(job: LinuxJob, offset: number, limit: number): string {
  const directory = linuxJobDirectory(job.id);
  return 'test -d ' + directory + ' || exit 44\n' +
    'if test -f ' + directory + '/exit; then cat ' + directory + '/exit; ' +
    'elif test -f ' + directory + '/boot && ! cmp -s ' + directory + '/boot /proc/sys/kernel/random/boot_id; then printf "interrupted\\n"; ' +
    // Completion can publish its receipt between the first file check and the process check.
    'elif test -f ' + directory + '/runner && ! kill -0 "$(cat ' + directory + '/runner)" 2>/dev/null; then ' +
    'if test -f ' + directory + '/exit; then cat ' + directory + '/exit; else printf "interrupted\\n"; fi; else printf "running\\n"; fi\n' +
    'if test -f ' + directory + '/output; then wc -c < ' + directory + '/output; tail -c +' + (offset + 1) + ' ' + directory + '/output | head -c ' + limit + '; else printf "0\\n"; fi';
}
export function linuxCancelCommand(job: LinuxJob): string {
  const directory = linuxJobDirectory(job.id);
  return 'test -f ' + directory + '/exit && exit 0\n' +
    'cmp -s ' + directory + '/boot /proc/sys/kernel/random/boot_id || exit 0\n' +
    'pid=$(cat ' + directory + '/pid) || exit 1\ncase "$pid" in ""|*[!0-9]*) exit 1;; esac\n' +
    stopGroup() + '\nn=0; while kill -0 -- -"$pid" 2>/dev/null; do test "$n" -ge 20 && exit 1; sleep 0.1; n=$((n+1)); done';
}
function stopGroup(): string {
  return 'kill -TERM -- -"$pid" 2>/dev/null || true\nsleep 1\nkill -KILL -- -"$pid" 2>/dev/null || true';
}
