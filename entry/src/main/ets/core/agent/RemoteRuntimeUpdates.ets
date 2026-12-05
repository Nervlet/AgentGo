import { HostProfile } from '../ssh/HostProfile';
import { AgentParams, AgentResult, AgentRuntimeUpdateStatus } from './AgentProtocol';
import { remoteInstallationKey } from './RemoteInstallationCache';
import { AGENT_API_VERSION, AgentHandshakeError } from './AgentHandshake';

export type RuntimeUpdatePhase = 'preparing' | 'waiting' | 'switching' | 'paused' | 'error' | 'idle';
export interface RuntimeUpdateView {
  phase: RuntimeUpdatePhase;
  legacy: boolean;
  blockedTitles: string[];
  commandJobs: number;
  otherWork: boolean;
  error: string;
  errorResource?: Resource;
}
export interface RuntimeUpdateClient {
  request: (host: HostProfile, method: string, params: AgentParams) => Promise<AgentResult>;
  dispose: () => void;
}
export type RuntimeUpdateProgress = (phase: RuntimeUpdatePhase, status?: AgentRuntimeUpdateStatus) => void;
export type RuntimeUpdateFactory = (progress: RuntimeUpdateProgress) => RuntimeUpdateClient;
type UpdateListener = (key: string, completed: boolean) => void;
class UpdatePlan {
  host: HostProfile;
  generation: number = 0;
  view: RuntimeUpdateView = { phase: 'paused', legacy: false, blockedTitles: [], commandJobs: 0, otherWork: false, error: '' };
  client?: RuntimeUpdateClient;
  constructor(host: HostProfile) {
    this.host = { id: host.id, name: host.name, hostname: host.hostname, port: host.port,
      username: host.username, authentication: host.authentication, credentialId: host.credentialId, localEnvironment: host.localEnvironment };
  }
}

/** One independent update connection per SSH identity. It never owns a chat or replays a task. */
export class RemoteRuntimeUpdates {
  private static factory?: RuntimeUpdateFactory;
  private static foregroundActive: boolean = true;
  private static plans: Map<string, UpdatePlan> = new Map<string, UpdatePlan>();
  private static listeners: Set<UpdateListener> = new Set<UpdateListener>();
  static configure(factory: RuntimeUpdateFactory): void { if (!RemoteRuntimeUpdates.factory) RemoteRuntimeUpdates.factory = factory; }
  static subscribe(listener: UpdateListener): () => void {
    RemoteRuntimeUpdates.listeners.add(listener); return (): void => { RemoteRuntimeUpdates.listeners.delete(listener); };
  }
  private static publish(key: string, completed: boolean = false): void {
    RemoteRuntimeUpdates.listeners.forEach((listener: UpdateListener) => { try { listener(key, completed); } catch (_) {} });
  }
  static view(host: HostProfile): RuntimeUpdateView | undefined {
    const value = RemoteRuntimeUpdates.plans.get(remoteInstallationKey(host))?.view;
    if (!value || value.phase === 'idle') return undefined;
    return { phase: value.phase, legacy: value.legacy, blockedTitles: value.blockedTitles.slice(), commandJobs: value.commandJobs,
      otherWork: value.otherWork, error: value.error, errorResource: value.errorResource };
  }
  static request(host: HostProfile, retry: boolean = false, legacy?: boolean): void {
    if (host.removed || host.localEnvironment === 'hishell' || !host.credentialId || !RemoteRuntimeUpdates.factory) return;
    const key = remoteInstallationKey(host);
    let plan = RemoteRuntimeUpdates.plans.get(key);
    if (plan && !retry && plan.view.phase !== 'idle' && plan.view.phase !== 'paused') return;
    if (!plan) { plan = new UpdatePlan(host); RemoteRuntimeUpdates.plans.set(key, plan); }
    if (legacy !== undefined) plan.view.legacy = legacy;
    if (!RemoteRuntimeUpdates.foregroundActive) { plan.view.phase = 'paused'; RemoteRuntimeUpdates.publish(key); return; }
    RemoteRuntimeUpdates.start(key, plan);
  }
  private static start(key: string, plan: UpdatePlan): void {
    plan.generation++; const generation = plan.generation;
    plan.client?.dispose(); plan.client = undefined;
    plan.view = { phase: 'preparing', legacy: plan.view.legacy, blockedTitles: [], commandJobs: 0, otherWork: false, error: '' };
    RemoteRuntimeUpdates.publish(key);
    // Defer construction so connection restoration is never serialized behind installation or maintenance.
    Promise.resolve().then(async (): Promise<void> => {
      if (!RemoteRuntimeUpdates.current(key, plan, generation) || !RemoteRuntimeUpdates.factory) return;
      let client: RuntimeUpdateClient | undefined;
      let registered: boolean = false;
      try {
        client = RemoteRuntimeUpdates.factory((phase: RuntimeUpdatePhase, status?: AgentRuntimeUpdateStatus): void => {
          if (!RemoteRuntimeUpdates.current(key, plan, generation)) return;
          const sessions = Array.isArray(status?.blockedSessions) ? status!.blockedSessions : [];
          plan.view.phase = phase;
          plan.view.blockedTitles = sessions.filter((entry) => !!entry && typeof entry.title === 'string').slice(0, 20)
            .map((entry) => entry.title.slice(0, 1000));
          plan.view.commandJobs = Number.isSafeInteger(status?.commandJobs) ? Math.max(0, status!.commandJobs) : 0;
          plan.view.otherWork = status?.pluginBusy === true || (status?.admissions ?? 0) > 0;
          RemoteRuntimeUpdates.publish(key);
        });
        if (!RemoteRuntimeUpdates.current(key, plan, generation)) return;
        plan.client = client; registered = true;
        await client.request(plan.host, 'hello', { protocolVersion: 3, apiVersion: AGENT_API_VERSION });
        if (!RemoteRuntimeUpdates.current(key, plan, generation)) return;
        plan.view.phase = 'idle'; RemoteRuntimeUpdates.publish(key, true);
      } catch (error) {
        if (!RemoteRuntimeUpdates.current(key, plan, generation)) return;
        const message = (error as Error)?.message;
        plan.view.phase = 'error'; plan.view.error = typeof message === 'string' ? message.slice(0, 600) : '';
        plan.view.errorResource = (error as AgentHandshakeError)?.resource;
        RemoteRuntimeUpdates.publish(key);
      } finally {
        if (plan.client === client) { plan.client = undefined; client?.dispose(); }
        else if (!registered) client?.dispose();
      }
    }).catch(() => {});
  }
  private static current(key: string, plan: UpdatePlan, generation: number): boolean {
    return RemoteRuntimeUpdates.foregroundActive && RemoteRuntimeUpdates.plans.get(key) === plan && plan.generation === generation;
  }
  static foreground(active: boolean): void {
    RemoteRuntimeUpdates.foregroundActive = active;
    RemoteRuntimeUpdates.plans.forEach((plan: UpdatePlan, key: string) => {
      if (active) { if (plan.view.phase === 'paused') RemoteRuntimeUpdates.start(key, plan); return; }
      if (plan.view.phase === 'idle' || plan.view.phase === 'error') return;
      plan.generation++; plan.client?.dispose(); plan.client = undefined;
      plan.view.phase = 'paused'; RemoteRuntimeUpdates.publish(key);
    });
  }
  static setHosts(hosts: HostProfile[]): void {
    const keys = new Set(hosts.filter((host: HostProfile) => !host.removed && host.localEnvironment !== 'hishell')
      .map((host: HostProfile) => remoteInstallationKey(host)));
    RemoteRuntimeUpdates.plans.forEach((plan: UpdatePlan, key: string) => {
      if (keys.has(key)) return;
      plan.generation++; plan.client?.dispose(); RemoteRuntimeUpdates.plans.delete(key); RemoteRuntimeUpdates.publish(key);
    });
  }
  static dispose(): void {
    RemoteRuntimeUpdates.plans.forEach((plan: UpdatePlan) => { plan.generation++; plan.client?.dispose(); });
    RemoteRuntimeUpdates.plans.clear(); RemoteRuntimeUpdates.factory = undefined;
  }
}
