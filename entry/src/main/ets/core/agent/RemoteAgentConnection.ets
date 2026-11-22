import { localized } from '../../shared/i18n/Localization';
import { HostProfile } from '../ssh/HostProfile';
import { AgentParams, AgentResult, AgentRuntimeUpdateStatus } from './AgentProtocol';
import { AgentRemoteError } from './AgentRpcClient';
import { RemoteBootstrap, RemoteInstallation } from './RemoteBootstrap';
import { AGENT_API_VERSION, AgentHandshakeError, requireCompatibleAgent } from './AgentHandshake';
import { remoteRuntimeNeedsUpdate } from './RemoteRuntimePolicy';

export interface RemoteConnectionDriver {
  readOnly?: boolean;
  attach: (installation: RemoteInstallation) => Promise<AgentResult>;
  request: (method: string, params: AgentParams) => Promise<AgentResult>;
  release: () => void;
  missing: (error: Error) => boolean;
  active: () => boolean;
  progress: (resource: Resource, phase?: string, status?: AgentRuntimeUpdateStatus) => void;
  deferUpdate?: (compatible: boolean) => void;
}
function errorCode(error: Error): string { return (error as AgentRemoteError).code ?? ''; }
function assertActive(driver: RemoteConnectionDriver): void {
  if (!driver.active()) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
}
async function request(driver: RemoteConnectionDriver, method: string, params: AgentParams): Promise<AgentResult> {
  assertActive(driver); return await driver.request(method, params);
}
async function pause(driver: RemoteConnectionDriver, milliseconds: number): Promise<void> {
  await new Promise<void>((resolve) => setTimeout(resolve, milliseconds));
  assertActive(driver);
}
async function reconnectAfterUpdate(driver: RemoteConnectionDriver, installation: RemoteInstallation): Promise<AgentResult> {
  for (let attempt = 0; attempt < 60; attempt++) {
    assertActive(driver); driver.release();
    await pause(driver, 500);
    try { return await driver.attach(installation); }
    catch (error) {
      assertActive(driver);
      if (installation.probeOnly && driver.missing(error as Error)) {
        if (installation.startCommand) { installation.command = installation.startCommand; installation.probeOnly = false; }
        continue;
      }
      if (errorCode(error as Error) !== 'SERVER_STOPPING') throw error as Error;
    }
  }
  throw new Error(localized($r('app.string.agent_remote_setup_timed_out_it_will_continue_after_reconnecting_308')));
}

async function updateStatus(driver: RemoteConnectionDriver, hello: AgentResult): Promise<AgentRuntimeUpdateStatus | undefined> {
  if (hello.capabilities?.includes('maintenance.drain')) return (await request(driver, 'server.updateStatus', {})).runtimeUpdate;
  if (hello.apiVersion !== AGENT_API_VERSION || hello.inspectionOnly) return undefined;
  const result = await request(driver, 'session.list', {});
  return { blockedSessions: (result.sessions ?? []).filter((entry) => !!entry.activeRunId), commandJobs: 0, pluginBusy: false, admissions: 0 };
}

/** Foreground connections restore compatible sessions immediately; only the independent updater waits for handover. */
export async function connectRemoteAgent(bootstrap: RemoteBootstrap, host: HostProfile,
  driver: RemoteConnectionDriver): Promise<RemoteInstallation> {
  assertActive(driver);
  if (driver.readOnly) {
    const existing = await bootstrap.discover(host); assertActive(driver);
    if (existing) {
      try {
        const hello = await driver.attach(existing); assertActive(driver); remoteRuntimeNeedsUpdate(hello, existing);
        requireCompatibleAgent(hello); return existing;
      } catch (error) { driver.release(); if (!driver.missing(error as Error)) throw error as Error; }
    }
    throw new AgentRemoteError('REMOTE_NOT_RUNNING', 'The remote Agent is not connected.');
  }
  let installation = await bootstrap.cached(host);
  let staged = installation !== undefined;
  let discovered = !staged;
  if (!installation) installation = await bootstrap.discover(host);
  if (!installation) { installation = await bootstrap.prepare(host); staged = true; }
  assertActive(driver);
  let hello: AgentResult | undefined;
  for (let attempt = 0; attempt < 3; attempt++) {
    assertActive(driver);
    try { hello = await driver.attach(installation); break; }
    catch (error) {
      assertActive(driver);
      if (errorCode(error as Error) === 'SERVER_STOPPING') {
        driver.release();
        if (installation.probeOnly) {
          const available = await bootstrap.discover(host);
          if (available?.conflictingBuild) throw new AgentHandshakeError($r('app.string.agent_remote_build_conflict'));
          if (available?.startCommand) {
            installation = available; installation.command = available.startCommand!; installation.probeOnly = false;
          } else { installation = await bootstrap.prepare(host); staged = true; }
        }
        hello = await reconnectAfterUpdate(driver, installation); break;
      }
      if (!driver.missing(error as Error) || attempt === 2) throw error as Error;
      if (installation.conflictingBuild) throw new AgentHandshakeError($r('app.string.agent_remote_build_conflict'));
      driver.release();
      if (staged && !discovered) {
        bootstrap.invalidate(host); staged = false; discovered = true;
        const available = await bootstrap.discover(host);
        if (available) { installation = available; continue; }
      }
      if (installation.probeOnly && installation.startCommand) {
        installation.command = installation.startCommand; installation.probeOnly = false;
      } else {
        if (staged) bootstrap.invalidate(host);
        installation = await bootstrap.prepare(host); staged = true;
      }
    }
  }
  if (!hello) throw new Error(localized($r('app.string.agent_agent_connection_is_no_longer_valid_150')));
  while (true) {
    assertActive(driver);
    if (!remoteRuntimeNeedsUpdate(hello, installation)) {
      requireCompatibleAgent(hello);
      if (hello.inspectionOnly) {
        hello = await request(driver, 'hello', { protocolVersion: 3, apiVersion: AGENT_API_VERSION });
        assertActive(driver); requireCompatibleAgent(hello);
      }
      return installation;
    }
    if (hello.apiVersion !== undefined && (!Number.isSafeInteger(hello.apiVersion) ||
      hello.apiVersion! <= 0 || hello.apiVersion! > AGENT_API_VERSION)) requireCompatibleAgent(hello);
    if (installation.conflictingBuild) throw new AgentHandshakeError($r('app.string.agent_remote_build_conflict'));
    if (driver.deferUpdate) {
      driver.deferUpdate(hello.apiVersion === AGENT_API_VERSION);
      if (hello.apiVersion !== AGENT_API_VERSION)
        throw new AgentHandshakeError($r('app.string.agent_runtime_legacy_update_pending'));
      requireCompatibleAgent(hello);
      if (hello.inspectionOnly) {
        hello = await request(driver, 'hello', { protocolVersion: 3, apiVersion: AGENT_API_VERSION });
        assertActive(driver); requireCompatibleAgent(hello);
      }
      return installation;
    }
    if (!Number.isSafeInteger(hello.pid) || hello.pid! <= 0 || !Array.isArray(hello.capabilities) ||
      !hello.capabilities.some((capability: string): boolean => capability === 'maintenance.idle' || capability === 'upgrade.idle'))
      throw new AgentHandshakeError($r('app.string.agent_runtime_maintenance_unavailable'));
    if (!staged) {
      driver.progress($r('app.string.agent_runtime_update_prepare'), 'preparing');
      assertActive(driver); driver.release(); installation = await bootstrap.prepare(host); staged = true;
      assertActive(driver); hello = await driver.attach(installation);
      continue;
    }
    let status: AgentRuntimeUpdateStatus | undefined;
    if (hello.capabilities?.includes('maintenance.drain')) {
      status = (await request(driver, 'server.prepareUpdate',
        { maintenance: true, expectedPid: hello.pid, targetVersion: installation.version })).runtimeUpdate;
    }
    try {
      // Intent is automatic policy, not a user confirmation. Both ends enforce forward-only releases.
      const result = await request(driver, 'server.shutdownIfIdle',
        { maintenance: true, expectedPid: hello.pid, targetVersion: installation.version });
      assertActive(driver);
      if (result.stopping !== true) throw new Error('Unconfirmed runtime handover');
      driver.progress($r('app.string.agent_runtime_update_switch'), 'switching');
    } catch (error) {
      assertActive(driver);
      if (errorCode(error as Error) === 'UPGRADE_BUSY') {
        try { status = await updateStatus(driver, hello); }
        catch (_) {
          assertActive(driver); hello = await reconnectAfterUpdate(driver, installation); continue;
        }
        driver.progress($r('app.string.agent_runtime_update_wait'), 'waiting', status);
        await pause(driver, 3000);
        continue;
      }
      if (errorCode(error as Error) !== 'SERVER_STOPPING' && errorCode(error as Error) !== 'UPGRADE_NOT_NEWER')
        throw new AgentHandshakeError($r('app.string.agent_runtime_update_unconfirmed'));
    }
    hello = await reconnectAfterUpdate(driver, installation);
  }
}
