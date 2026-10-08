import { BuiltinPluginDetail } from './BuiltinPluginDetail';
import { SettingsRow } from './SettingsRow';
import { PluginService, PluginSnapshot } from '../../../core/application/PluginService';

@Component
export struct LocalLinuxPlugin {
  @Prop detailVisible: boolean = false;
  onOpen: () => void = (): void => {};
  onBusyChanged: (busy: boolean) => void = (_busy: boolean): void => {};
  @State private snapshot: PluginSnapshot | undefined = undefined;
  @State private busy: boolean = false;
  @State private error: string = '';
  private active: boolean = false;
  private unsubscribe?: () => void;
  aboutToAppear(): void {
    this.active = true;
    this.unsubscribe = PluginService.subscribe((value: PluginSnapshot): void => {
      if (this.active && value.pluginId === 'local-linux') this.snapshot = value;
    });
    this.load();
  }
  aboutToDisappear(): void { this.active = false; this.unsubscribe?.(); this.unsubscribe = undefined; this.onBusyChanged(false); }
  private async load(): Promise<void> {
    try { const value = await PluginService.get('local-linux', 'local'); if (this.active) { this.snapshot = value; this.error = ''; } }
    catch (error) { if (this.active) this.error = (error as Error).message; }
  }
  private async toggle(enabled: boolean): Promise<void> {
    if (!this.snapshot || this.busy) return;
    this.busy = true; this.onBusyChanged(true); this.error = '';
    try { await PluginService.setEnabled('local-linux', 'local', enabled, this.snapshot.revision); await this.load(); }
    catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { if (this.active) { this.busy = false; this.onBusyChanged(false); } }
  }
  private async prepare(): Promise<void> {
    if (!this.snapshot) { await this.load(); return; }
    this.busy = true; this.onBusyChanged(true); this.error = '';
    try { await PluginService.install('local-linux', 'local', this.snapshot.revision); await this.load(); }
    catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { if (this.active) { this.busy = false; this.onBusyChanged(false); } }
  }
  private status(): string {
    if (this.error) return this.snapshot ? '操作失败' : '读取失败';
    if (!this.snapshot) return '正在读取';
    if (!this.snapshot.config.enabled) return '已关闭';
    if (this.snapshot.linux?.state === 'paused') return '已暂停';
    if (this.snapshot.linux?.state === 'preparing') return '正在准备';
    if (this.snapshot.linux?.state === 'error') return '准备失败';
    if ((this.snapshot.linux?.activeJobs ?? 0) > 0) return '命令运行中';
    if (this.snapshot.linux?.state === 'ready') return '运行就绪';
    return this.snapshot.linux?.installed ? '环境已安装' : '待下载';
  }
  build() {
    Column() {
    if (!this.detailVisible) SettingsRow({ rowId: 'builtin-plugin-local-linux', pluginId: 'local-linux', title: '本机 Linux',
      description: '命令、文件与开发工具', status: this.status(), tone: this.error ? 'warning' : 'neutral', onOpen: this.onOpen })
    else BuiltinPluginDetail({ detailId: 'local-linux-detail', title: '本机 Linux',
      description: '在手机运行命令和开发工具。',
      details: '基础环境约 62 MB。Git、Python 和 Node 按需安装。所有手机会话共享 /workspace，归档会话不删除文件。',
      showSwitch: true, switchOn: this.snapshot?.config.enabled ?? true, canToggle: !!this.snapshot && !this.busy,
      toggleId: 'local-linux-enabled', toggleLabel: '启用本机 Linux', onToggle: (enabled: boolean): void => { this.toggle(enabled); },
      status: this.status(),
      error: this.error || (this.snapshot?.linux?.state === 'error' ? this.snapshot.linux.message : ''),
      actionId: 'local-linux-prepare', actionLabel: !this.snapshot && this.error ? '重试' : this.snapshot?.linux?.state === 'preparing' ||
        this.snapshot?.linux?.state === 'ready' ? '' : this.snapshot?.linux?.installed ? '启动环境' : '准备环境',
      progress: this.snapshot?.linux?.state === 'preparing' ? this.snapshot.linux.message : '',
      canAct: !this.busy && (this.snapshot ? this.snapshot.config.enabled && this.snapshot.linux?.state !== 'preparing' : !!this.error),
      onAction: (): void => { this.prepare(); } })
    }.width('100%')
  }
}
