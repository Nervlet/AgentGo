// This supervisor lives with the daemon IPC channel. A daemon crash must not
// leave an unowned proxy process behind. Phone SSH disconnects do not close IPC.
import { spawn } from 'node:child_process';
const [executable, ...args] = process.argv.slice(2);
const child = spawn(executable, args, { stdio: 'ignore' });
let ending = false;
function stop() {
  if (ending) return; ending = true;
  child.kill('SIGTERM');
  setTimeout(()=>{ child.kill('SIGKILL'); process.exit(1); }, 1000).unref();
}
process.on('disconnect', stop); process.on('SIGTERM', stop); process.on('SIGINT', stop);
child.once('error', ()=>process.exit(1));
child.once('exit', code=>process.exit(code ?? 1));
