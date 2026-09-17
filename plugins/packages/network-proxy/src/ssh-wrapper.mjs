import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
const quote = text => `'${text.replaceAll("'", "'\\''")}'`;
export function sshArguments(args, node = process.execPath) {
  const index = args.findIndex(value => /^(?:git@)?(?:github\.com|ssh\.github\.com)$/i.test(value));
  if (index < 0 || args.includes('-G')) return args;
  const prefix = args.slice(0, index), suffix = args.slice(index + 1);
  // Only GitHub receives this ProxyCommand; unrelated Git SSH hosts retain
  // normal SSH config, authentication and host-key verification.
  const target = args[index].includes('@') ? 'git@ssh.github.com' : 'ssh.github.com';
  return ['-o', `ProxyCommand=${quote(node)} ${quote(fileURLToPath(new URL('./ssh-tunnel.mjs', import.meta.url)))} %h %p`, '-o', 'HostKeyAlias=github.com', '-p', '443', ...prefix, target, ...suffix];
}
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const child = spawn('/usr/bin/ssh', sshArguments(process.argv.slice(2)), { stdio: 'inherit' });
  child.once('error', ()=>{ process.stderr.write('无法启动 SSH\n'); process.exit(1); });
  child.once('exit', code=>process.exit(code ?? 1));
  process.on('SIGTERM', ()=>child.kill('SIGTERM')); process.on('SIGINT', ()=>child.kill('SIGINT'));
}
