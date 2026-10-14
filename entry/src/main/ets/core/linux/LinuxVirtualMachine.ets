import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import native from 'libagentgo_linux.so';
import { RemoteRuntimeCache } from '../agent/RemoteRuntimeCache';
import { RemoteTarget } from '../agent/RemoteBootstrap';
import { LinuxJob, LinuxJobOutput, LinuxSandboxBackend } from './LinuxSandboxModels';
import { linuxStartCommand, linuxReadCommand, linuxCancelCommand } from './LinuxGuestCommands';
import { linuxOutputPage } from './LinuxOutput';

interface GuestManifest { kernel: RemoteTarget; rootfs: RemoteTarget; }
interface GuestArguments { path?: string; arg?: string[]; pid?: number; 'capture-output'?: boolean; }
interface GuestValue { pid?: number; exited?: boolean; exitcode?: number; signal?: number; outData?: string; outTruncated?: boolean; }
interface GuestResponse { return?: Record<string, Object | undefined>; error?: GuestError; }
interface GuestError { desc?: string; }
interface GuestRequest { execute: string; arguments?: GuestArguments; }
export interface LinuxShellResult { exitCode: number; bytes: Uint8Array; }

/** A headless native worker owns the process-lifetime QEMU instance. Only the workspace is exported to its guest. */
export class LinuxVirtualMachine implements LinuxSandboxBackend {
  private context: common.UIAbilityContext;
  private directory: string;
  private boot?: Promise<void>;
  private ready: boolean = false;
  private paused: boolean = false;
  private control: Promise<void> = Promise.resolve();
  constructor(context: common.UIAbilityContext) { this.context = context; this.directory = context.filesDir + '/linux'; }
  installed(): boolean { return fs.accessSync(this.directory + '/image-ready') && fs.accessSync(this.directory + '/rootfs.qcow2') && fs.accessSync(this.directory + '/kernel'); }
  running(): boolean { return this.ready && native.state() === 'running'; }
  private check(): void { if (this.paused) throw new Error(localized($r('app.string.workspace_local_linux_is_paused_return_to_the_app'))); }
  private async request(channel: string, request: GuestRequest): Promise<GuestValue> {
    const response = JSON.parse(await native.request(this.directory + (channel === 'guest' ? '/qga' : '/qmp'), channel, JSON.stringify(request))) as GuestResponse;
    if (response.error) throw new Error(response.error.desc ?? localized($r('app.string.workspace_linux_control_request_failed')));
    const value = response.return ?? {};
    return { pid: value['pid'] as number | undefined, exited: value['exited'] as boolean | undefined,
      exitcode: value['exitcode'] as number | undefined, signal: value['signal'] as number | undefined,
      outData: value['out-data'] as string | undefined, outTruncated: value['out-truncated'] as boolean | undefined };
  }
  async shell(script: string): Promise<LinuxShellResult> {
    this.check();
    const started = await this.request('guest', { execute: 'guest-exec', arguments: { path: '/bin/sh', arg: ['-c', script], 'capture-output': true } });
    if (!started.pid) throw new Error(localized($r('app.string.workspace_linux_did_not_return_a_command_process')));
    for (let count = 0; count < 400; count++) {
      const result = await this.request('guest', { execute: 'guest-exec-status', arguments: { pid: started.pid } });
      if (result.exited) {
        if (result.outTruncated) throw new Error(localized($r('app.string.workspace_linux_control_output_exceeds_the_limit')));
        return { exitCode: result.exitcode ?? (128 + (result.signal ?? 0)),
          bytes: result.outData ? new util.Base64Helper().decodeSync(result.outData) : new Uint8Array(0) };
      }
      await new Promise<void>((resolve): void => { setTimeout(resolve, 100); });
    }
    throw new Error(localized($r('app.string.workspace_linux_control_command_did_not_respond_in_time')));
  }
  prepare(progress: (message: string) => void): Promise<void> {
    if (native.state() === 'failed' || native.state() === 'stopped') {
      this.ready = false; return Promise.reject(new Error(localized($r('app.string.workspace_linux_stopped_restart_agentgo_and_try_again_workspace'))));
    }
    if (this.ready) return Promise.resolve();
    if (this.boot) return this.boot;
    const pending = this.startVm(progress).finally((): void => { if (this.boot === pending) this.boot = undefined; });
    this.boot = pending; return pending;
  }
  private async startVm(progress: (message: string) => void): Promise<void> {
    this.check();
    if (!fs.accessSync(this.directory)) fs.mkdirSync(this.directory, true);
    const workspace = this.context.filesDir + '/local-workspace';
    if (!fs.accessSync(workspace)) fs.mkdirSync(workspace);
    if (fs.lstatSync(workspace).isSymbolicLink()) throw new Error(localized($r('app.string.workspace_the_phone_workspace_cannot_be_a_symbolic_link')));
    if (!this.installed()) {
      const manifest = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(await this.context.resourceManager.getRawFileContent('linux-runtime.json'))) as GuestManifest;
      const cache = new RemoteRuntimeCache(this.context, (): boolean => this.paused, progress, 'linux-runtime');
      const artifacts: RemoteTarget[] = [manifest.kernel, manifest.rootfs];
      const names: string[] = ['kernel', 'rootfs.qcow2'];
      for (let index = 0; index < artifacts.length; index++) {
        const destination = this.directory + '/' + names[index];
        // An existing writable disk belongs to the user, even after an interrupted installation.
        if (index === 1 && fs.accessSync(destination)) continue;
        progress(index === 0 ? localized($r('app.string.workspace_downloading_the_linux_kernel')) : localized($r('app.string.workspace_downloading_the_linux_base_environment')));
        const file = await cache.acquire(artifacts[index]);
        try { this.check(); await fs.copyFile(file.path, destination + '.pending'); fs.renameSync(destination + '.pending', destination); }
        finally { file.release(); }
      }
      const file = fs.openSync(this.directory + '/image-ready', fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
      fs.closeSync(file);
    }
    this.check(); progress(localized($r('app.string.workspace_starting_local_linux_this_may_take_a_few')));
    if (native.state() === 'idle') {
      for (const name of ['qmp', 'qga']) { const path = this.directory + '/' + name; if (fs.accessSync(path)) fs.unlinkSync(path); }
      const args = ['-machine', 'virt', '-cpu', 'max,sve=off,pmu=off', '-accel', 'tcg,thread=single,tb-size=64', '-smp', '1', '-m', '512M',
        '-display', 'none', '-monitor', 'none', '-serial', 'file:' + this.directory + '/console.log', '-nodefaults', '-no-reboot',
        '-kernel', this.directory + '/kernel', '-append', 'console=ttyAMA0 root=/dev/sda rw rootwait init=/init',
        '-drive', 'if=none,id=root,format=qcow2,file=' + this.directory + '/rootfs.qcow2',
        '-device', 'virtio-scsi-pci,id=scsi', '-device', 'scsi-hd,drive=root',
        '-netdev', 'user,id=net0', '-device', 'virtio-net-pci,netdev=net0,romfile=',
        '-fsdev', 'local,id=workspace,path=' + workspace + ',security_model=none',
        '-device', 'virtio-9p-pci,fsdev=workspace,mount_tag=hostshare',
        '-qmp', 'unix:' + this.directory + '/qmp,server=on,wait=off',
        '-chardev', 'socket,id=qga,path=' + this.directory + '/qga,server=on,wait=off',
        '-device', 'virtio-serial-pci,id=serial', '-device', 'virtserialport,bus=serial.0,chardev=qga,name=org.qemu.guest_agent.0'];
      for (let slot = 0; slot < 8; slot++) {
        const path = this.terminalPath(slot);
        if (fs.accessSync(path)) fs.unlinkSync(path);
        args.push('-chardev', 'socket,id=term' + slot + ',path=' + path + ',server=on,wait=off',
          '-device', 'virtconsole,bus=serial.0,chardev=term' + slot + ',name=agentgo.terminal.' + slot);
      }
      native.start([this.directory].concat(args).join('\n'));
    }
    let connected = false;
    const deadline = Date.now() + 600000;
    while (Date.now() < deadline) {
      this.check();
      if (native.state() !== 'running') throw new Error(localized($r('app.string.workspace_linux_failed_to_start_restart_the_app_and')));
      try { await this.request('guest', { execute: 'guest-ping' }); connected = true; break; } catch (_) {}
      await new Promise<void>((resolve): void => { setTimeout(resolve, 1000); });
    }
    if (!connected) {
      // Keep the same worker on retries: QEMU global state cannot be initialized twice.
      throw new Error(localized($r('app.string.workspace_local_linux_startup_did_not_finish_try_again')));
    }
    const mounted = await this.shell('mkdir -p /workspace /var/lib/agentgo/jobs\n' +
      'if ! awk \'$2=="/workspace" {found=1} END {exit !found}\' /proc/mounts; then\n' +
      // The upstream image may have mounted this tag during OpenRC startup; reuse that one 9p channel.
      'share=$(awk \'$1=="hostshare" && $3=="9p" {print $2; exit}\' /proc/mounts)\n' +
      'if test -n "$share"; then mount -o bind "$share" /workspace; else mount -t 9p -o trans=virtio,version=9p2000.L hostshare /workspace; fi\nfi');
    if (mounted.exitCode !== 0) throw new Error(localized($r('app.string.workspace_linux_workspace_mount_failed_phone_files_are_unchanged')));
    this.ready = true;
  }
  terminalPath(slot: number): string {
    if (!Number.isInteger(slot) || slot < 0 || slot >= 8) throw new Error(localized($r('app.string.workspace_invalid_local_terminal')));
    return this.directory + '/terminal-' + slot;
  }
  pause(paused: boolean): Promise<void> {
    this.paused = paused;
    const next = this.control.then(async (): Promise<void> => {
      if (native.state() !== 'running') return;
      await this.request('monitor', { execute: this.paused ? 'stop' : 'cont' });
    });
    this.control = next.catch((): void => {}); return next;
  }
  async start(job: LinuxJob): Promise<void> {
    await this.prepare((): void => {}); this.check(); const result = await this.shell(linuxStartCommand(job));
    if (result.exitCode !== 0) throw new Error(localized($r('app.string.workspace_linux_did_not_accept_the_command')));
  }
  async read(job: LinuxJob, offset: number, limit: number): Promise<LinuxJobOutput> {
    await this.prepare((): void => {}); this.check();
    const result = await this.shell(linuxReadCommand(job, offset, limit + 3));
    if (result.exitCode === 44) return { status: 'interrupted', output: localized($r('app.string.workspace_linux_has_no_record_of_this_command_the')), nextOffset: offset, size: 0 };
    if (result.exitCode !== 0) throw new Error(localized($r('app.string.workspace_could_not_read_local_command_output')));
    const first = result.bytes.indexOf(10), second = result.bytes.indexOf(10, first + 1);
    if (first < 0 || second < 0) throw new Error(localized($r('app.string.workspace_invalid_local_command_state')));
    const decoder = util.TextDecoder.create('utf-8');
    const status = decoder.decodeToString(result.bytes.slice(0, first));
    const size = Number(decoder.decodeToString(result.bytes.slice(first + 1, second)).trim());
    const bytes = linuxOutputPage(result.bytes.slice(second + 1), limit, status === 'running');
    if (!Number.isSafeInteger(size) || size < 0 || size > 1048576 || (!['running', 'interrupted'].includes(status) && !/^\d+$/.test(status))) throw new Error(localized($r('app.string.workspace_invalid_local_command_state')));
    const exitCode = ['running', 'interrupted'].includes(status) ? undefined : Number(status);
    return { status: status === 'interrupted' ? 'interrupted' : exitCode === undefined ? 'running' : exitCode === 0 ? 'completed' : 'failed',
      output: decoder.decodeToString(bytes), nextOffset: offset + bytes.length, size, exitCode };
  }
  async cancel(job: LinuxJob): Promise<void> {
    const result = await this.shell(linuxCancelCommand(job));
    if (result.exitCode !== 0) throw new Error(localized($r('app.string.workspace_stop_not_confirmed_check_the_local_task_again')));
  }
}
