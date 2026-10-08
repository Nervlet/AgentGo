import { LinuxJob, LinuxJobOutput, LinuxSandboxBackend, LinuxSandboxDisk, LinuxSandboxPersistence,
  LinuxSandboxSnapshot, LinuxJobStatus, copyLinuxJob, linuxDirectory, linuxJobActive } from './LinuxSandboxModels';

/** Owns durable command receipts. Boot, downloads and guest RPC are separate from this state machine. */
export class LinuxSandboxService {
  private disk: LinuxSandboxDisk = { enabled: true, revision: 0, jobs: [] };
  private backend: LinuxSandboxBackend;
  private persistence: LinuxSandboxPersistence;
  private newId: () => string;
  private changed: () => void;
  private allowed: boolean = true;
  private preparing?: Promise<void>;
  private message: string = '';
  private state: string = 'idle';
  private queue: Promise<void> = Promise.resolve();
  private pumping: boolean = false;
  private starts: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private readFailures: Map<string, number> = new Map<string, number>();
  constructor(backend: LinuxSandboxBackend, persistence: LinuxSandboxPersistence, newId: () => string, changed: () => void) {
    this.backend = backend; this.persistence = persistence; this.newId = newId; this.changed = changed;
    const saved = persistence.load();
    if (saved) {
      if (typeof saved.enabled !== 'boolean' || !Number.isSafeInteger(saved.revision) || saved.revision < 0 || !Array.isArray(saved.jobs))
        throw new Error('本机 Linux 状态无法读取，原文件已保留');
      this.disk = saved;
      // A new app process cannot resume an old guest process. Never resubmit an accepted command.
      this.disk.jobs.forEach((job: LinuxJob): void => {
        if (linuxJobActive(job)) { job.status = 'interrupted'; job.message = 'App 已重启，原命令不会自动重跑；请检查文件和已产生的结果'; }
      });
      this.persistence.save(this.disk);
    }
  }
  snapshot(): LinuxSandboxSnapshot {
    const stopped = this.state === 'ready' && !this.backend.running();
    return { enabled: this.disk.enabled, revision: this.disk.revision, installed: this.backend.installed(),
      state: !this.disk.enabled ? 'disabled' : !this.allowed ? 'paused' : stopped ? 'error' : this.state,
      message: stopped ? 'Linux 已停止，请重启 App；工作文件保留' : this.message, activeJobs: this.disk.jobs.filter(linuxJobActive).length };
  }
  private commit(next: LinuxSandboxDisk): void { this.persistence.save(next); this.disk = next; this.changed(); }
  private update(id: string, status: LinuxJobStatus, message: string = '', exitCode?: number): void {
    const jobs = this.disk.jobs.map((job: LinuxJob): LinuxJob => {
      const next = copyLinuxJob(job);
      if (job.id === id) { next.status = status; next.message = message; next.exitCode = exitCode; next.updatedAt = Date.now(); }
      return next;
    });
    this.commit({ enabled: this.disk.enabled, revision: this.disk.revision, jobs });
  }
  private serial<T>(operation: () => Promise<T>): Promise<T> {
    const result = this.queue.then(operation); this.queue = result.then((): void => {}, (): void => {}); return result;
  }
  async setEnabled(enabled: boolean, revision?: number): Promise<LinuxSandboxSnapshot> {
    return this.serial(async (): Promise<LinuxSandboxSnapshot> => {
      if (revision !== undefined && revision !== this.disk.revision) throw new Error('配置已更新，请重新读取');
      if (enabled === this.disk.enabled) return this.snapshot();
      await this.backend.pause(!enabled || !this.allowed);
      try { this.commit({ enabled, revision: this.disk.revision + 1, jobs: this.disk.jobs }); }
      catch (error) { await this.backend.pause(!this.disk.enabled || !this.allowed); throw error as Error; }
      if (enabled) this.wake();
      return this.snapshot();
    });
  }
  setAllowed(allowed: boolean): void {
    if (this.allowed === allowed) return;
    this.allowed = allowed;
    this.changed();
    this.serial(async (): Promise<void> => {
      await this.backend.pause(!this.allowed || !this.disk.enabled);
      if (this.allowed && this.disk.enabled) this.wake();
    }).catch((error: Error): void => { this.message = error.message; this.changed(); });
  }
  install(): void { this.assertEnabled(); this.ensure().catch((): void => {}); }
  async prepare(): Promise<void> { this.assertEnabled(); await this.ensure(); this.assertEnabled(); }
  available(): boolean { return this.disk.enabled && this.allowed; }
  private assertEnabled(): void {
    if (!this.disk.enabled) throw new Error('本机 Linux 插件已关闭，请在插件设置中开启');
    if (!this.allowed) throw new Error('本机执行已暂停，请返回 App 后继续');
  }
  private ensure(): Promise<void> {
    if (this.state === 'ready' && this.backend.running()) return Promise.resolve();
    if (this.preparing) return this.preparing;
    this.state = 'preparing'; this.changed();
    const pending = this.backend.prepare((message: string): void => { this.message = message; this.changed(); })
      .then(async (): Promise<void> => { await this.backend.pause(!this.allowed || !this.disk.enabled); this.state = 'ready'; this.message = ''; this.changed(); })
      .catch((error: Error): void => { this.state = 'error'; this.message = error.message; this.changed(); throw error; })
      .finally((): void => { if (this.preparing === pending) this.preparing = undefined; });
    this.preparing = pending; return pending;
  }
  submit(sessionId: string, operationId: string, command: string, cwd: string = '/workspace', timeoutSeconds: number = 300): LinuxJob {
    const previous = this.disk.jobs.find((job: LinuxJob): boolean => !!operationId && job.operationId === operationId && job.sessionId === sessionId);
    if (previous) {
      if (previous.command !== command || previous.cwd !== cwd || previous.timeoutSeconds !== timeoutSeconds) throw new Error('同一操作 ID 的命令参数不一致');
      return copyLinuxJob(previous);
    }
    this.assertEnabled();
    if (!sessionId || !command.trim() || command.length > 16000 || command.includes('\u0000')) throw new Error('本机命令无效');
    linuxDirectory(cwd);
    if (!Number.isInteger(timeoutSeconds) || timeoutSeconds < 1 || timeoutSeconds > 3600) throw new Error('命令限时应为 1 至 3600 秒');
    if (this.disk.jobs.filter(linuxJobActive).length >= 4) throw new Error('最多同时运行 4 个本机命令，请先查询或停止已有任务');
    if (this.disk.jobs.length >= 1000) throw new Error('本机命令记录已达到上限，请清理不再需要的会话');
    const job: LinuxJob = { id: this.newId(), operationId, sessionId, command, cwd, timeoutSeconds, status: 'preparing',
      createdAt: Date.now(), updatedAt: Date.now(), message: '正在准备本机 Linux；请使用 read_local_job 查询' };
    this.commit({ enabled: this.disk.enabled, revision: this.disk.revision, jobs: this.disk.jobs.concat([job]) }); this.wake(); return copyLinuxJob(job);
  }
  private wake(): void {
    this.pump().catch((error: Error): void => { this.state = 'error'; this.message = error.message; this.changed(); });
  }
  private async pump(): Promise<void> {
    if (this.pumping || !this.allowed || !this.disk.enabled || !this.disk.jobs.some((job: LinuxJob): boolean => job.status === 'preparing')) return;
    this.pumping = true;
    try {
      await this.ensure();
      while (this.allowed && this.disk.enabled) {
        const job = this.disk.jobs.find((value: LinuxJob): boolean => value.status === 'preparing');
        if (!job) break;
        // Commit before crossing the guest boundary. A lost launch reply never makes the command replayable.
        this.update(job.id, 'running');
        const starting = this.backend.start(job); this.starts.set(job.id, starting);
        try { await starting; }
        catch (error) { this.update(job.id, 'interrupted', (error as Error).message + '；请查询原任务，不要重复提交'); }
        finally { this.starts.delete(job.id); }
      }
    } catch (error) {
      if (this.allowed && this.disk.enabled)
        this.disk.jobs.filter((job: LinuxJob): boolean => job.status === 'preparing').forEach((job: LinuxJob): void => this.update(job.id, 'failed', (error as Error).message));
    } finally { this.pumping = false; this.changed(); }
  }
  list(sessionId: string): LinuxJob[] { return this.disk.jobs.filter((job: LinuxJob): boolean => job.sessionId === sessionId).map(copyLinuxJob); }
  async refresh(): Promise<void> {
    if (!this.allowed || !this.disk.enabled || this.state !== 'ready') return;
    for (const job of this.disk.jobs.filter((value: LinuxJob): boolean => value.status === 'running')) {
      try { await this.read(job.sessionId, job.id, 0, 4); this.readFailures.delete(job.id); }
      catch (_) {
        const failures = (this.readFailures.get(job.id) ?? 0) + 1; this.readFailures.set(job.id, failures);
        if (failures >= 3 || !this.backend.running()) {
          this.update(job.id, 'interrupted', '无法确认 Linux 命令状态，请查询原任务；必要时重启 App，不要重复提交');
          this.readFailures.delete(job.id);
        }
      }
    }
  }
  private job(sessionId: string, id: string): LinuxJob {
    const job = this.disk.jobs.find((value: LinuxJob): boolean => value.id === id && value.sessionId === sessionId);
    if (!job) throw new Error('找不到当前会话的本机任务'); return job;
  }
  async read(sessionId: string, id: string, offset: number = 0, limit: number = 16000): Promise<LinuxJobOutput> {
    this.job(sessionId, id);
    if (!Number.isInteger(offset) || offset < 0 || !Number.isInteger(limit) || limit < 1 || limit > 32000) throw new Error('输出分页参数无效');
    const starting = this.starts.get(id); if (starting) await starting.catch((): void => {});
    const job = this.job(sessionId, id);
    if (job.status === 'preparing' || !this.allowed || !this.disk.enabled) return { status: job.status, output: job.message, nextOffset: offset, size: 0 };
    await this.ensure();
    const result = await this.backend.read(job, offset, limit);
    const current = this.job(sessionId, id);
    if (['running', 'interrupted'].includes(current.status) && result.status !== current.status)
      this.update(id, result.status, result.status === 'interrupted' ? 'Linux 进程已中断，原命令不会自动重跑' : '', result.exitCode);
    if (['cancelled', 'failed'].includes(current.status)) result.status = current.status;
    return result;
  }
  async cancel(sessionId: string, id: string): Promise<LinuxJob> {
    this.job(sessionId, id);
    const starting = this.starts.get(id); if (starting) await starting.catch((): void => {});
    const job = this.job(sessionId, id);
    if (!linuxJobActive(job) && job.status !== 'interrupted') return copyLinuxJob(job);
    if (job.status === 'running' || job.status === 'interrupted') { this.assertEnabled(); await this.backend.cancel(job); }
    this.update(id, 'cancelled', '命令已停止，已产生的文件保留'); return copyLinuxJob(this.job(sessionId, id));
  }
  forget(sessionId: string): void {
    if (this.disk.jobs.some((job: LinuxJob): boolean => job.sessionId === sessionId && linuxJobActive(job))) throw new Error('请先停止本机会话命令');
    this.commit({ enabled: this.disk.enabled, revision: this.disk.revision, jobs: this.disk.jobs.filter((job: LinuxJob): boolean => job.sessionId !== sessionId) });
  }
}
