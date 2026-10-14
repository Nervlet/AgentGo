import { LanguageRuntime } from '../app/LanguageRuntime';
import { rpc } from '@kit.IPCKit';
import { AppDiagnosticsRuntime } from '../features/settings/service/AppDiagnosticsRuntime';
import { TaskSurfaceRuntime } from '../app/TaskSurfaceRuntime';
import { MembershipRuntime } from '../app/MembershipRuntime';
import { ApplicationRuntime } from '../app/ApplicationRuntime';
import { AppAppearanceRuntime } from '../app/AppAppearanceRuntime';
import { AppZoomRuntime } from '../app/AppZoomRuntime';
import { WorkspaceRuntime } from '../features/workspace/service/WorkspaceRuntime';
import {
  AbilityConstant,
  Configuration,
  ConfigurationConstant,
  UIAbility,
  Want
} from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import BuildProfile from 'BuildProfile';
import { CredentialRuntime } from '../core/credentials/CredentialRuntime';
import { AgentAccountRuntime } from '../core/agent/AgentAccountRuntime';
import { WorkbenchWindowController } from '../app/WorkbenchWindowController';
import { NetworkProxyRuntime } from '../core/network/NetworkProxyRuntime';
import { CuratedPluginRuntime } from '../core/plugins/CuratedPluginRuntime';
import { taskSurfaceRequestId, taskSurfaceEditRequestId, taskSurfaceListRequest, taskCardRefreshRequest } from '../core/application/TaskSurfaceNavigation';

const DOMAIN = 0x0000;

class TaskCardRefreshReply implements rpc.Parcelable {
  marshalling(data: rpc.MessageSequence): boolean { data.writeInt(0); return true; }
  unmarshalling(_data: rpc.MessageSequence): boolean { return true; }
}

export default class EntryAbility extends UIAbility {
  private mainWindow?: window.Window;

  private updateSystemBarTheme(colorMode?: ConfigurationConstant.ColorMode): void {
    const theme = AppAppearanceRuntime.preferences().theme;
    const isDark = theme === 'dark' || (theme === 'system' && (colorMode ?? this.context.config.colorMode) === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    const contentColor = isDark ? '#F4F5F7' : '#191B20';

    AppStorage.setOrCreate('isDarkMode', isDark);
    AppAppearanceRuntime.refreshColors(isDark);

    this.mainWindow?.setWindowSystemBarProperties({
      // Page backgrounds and modal scrims draw through the system safe areas.
      statusBarColor: '#00000000',
      navigationBarColor: '#00000000',
      isStatusBarLightIcon: isDark,
      isNavigationBarLightIcon: isDark,
      statusBarContentColor: contentColor,
      navigationBarContentColor: contentColor
    }).catch(() => {
      hilog.error(DOMAIN, 'NervletSSH', 'Failed to update system bar theme');
    });
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    LanguageRuntime.configure(this.context);
    AppDiagnosticsRuntime.configure(this.context);
    CuratedPluginRuntime.setDiagnosticHandler((state): void => AppDiagnosticsRuntime.curated(state));
    if (launchParam.launchReason !== AbilityConstant.LaunchReason.CALL) this.receiveTaskSurfaceWant(want);
    this.callee.on('refreshTaskCard', (data: rpc.MessageSequence): rpc.Parcelable => {
      const id = taskCardRefreshRequest(data.readString());
      if (id) TaskSurfaceRuntime.refreshCard(this.context.filesDir, id).catch((): void => {
        hilog.warn(DOMAIN, 'AgentGoTaskSurface', 'Card state refresh failed');
      });
      return new TaskCardRefreshReply();
    });
    AppAppearanceRuntime.configure(this.context);
    AppZoomRuntime.configure(this.context);
    MembershipRuntime.configure(this.context);
    NetworkProxyRuntime.configure(this.context);
    if (BuildProfile.DEBUG) {
      webview.WebviewController.setWebDebuggingAccess(true);
    }
    hilog.info(DOMAIN, 'NervletSSH', 'EntryAbility created');
  }

  private receiveTaskSurfaceWant(want: Want): void {
    const id = taskSurfaceRequestId(want.parameters);
    if (id) AppStorage.setOrCreate('taskSurfaceOpenTaskId', id);
    else if (taskSurfaceListRequest(want.parameters)) AppStorage.setOrCreate('taskSurfaceOpenList', taskSurfaceListRequest(want.parameters));
    else {
      const formId = taskSurfaceEditRequestId(want.parameters);
      if (formId) AppStorage.setOrCreate('taskSurfaceOpenEditorId', formId);
    }
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (launchParam.launchReason !== AbilityConstant.LaunchReason.CALL) this.receiveTaskSurfaceWant(want);
  }

  onDestroy(): void {
    LanguageRuntime.detach();
    this.callee.off('refreshTaskCard');
    MembershipRuntime.dispose();
    AgentAccountRuntime.cancelCodexLogin();
    AgentAccountRuntime.cancelChatGptLogin();
    ApplicationRuntime.dispose(); AppDiagnosticsRuntime.dispose();
    NetworkProxyRuntime.dispose();
    CuratedPluginRuntime.dispose();
    WorkspaceRuntime.dispose();
    WorkbenchWindowController.detach();
    AppZoomRuntime.detach();
    CredentialRuntime.lock();
    hilog.info(DOMAIN, 'NervletSSH', 'EntryAbility destroyed');
  }

  onForeground(): void {
    LanguageRuntime.refresh();
    AppDiagnosticsRuntime.foreground(true);
    AppZoomRuntime.refreshDisplay();
    MembershipRuntime.foreground(true);
    WorkbenchWindowController.foreground(true);
    ApplicationRuntime.foreground(true);
    CredentialRuntime.foreground(true);
    AppStorage.setOrCreate('workbenchForeground', true);
  }

  onBackground(): void {
    AppDiagnosticsRuntime.foreground(false);
    MembershipRuntime.foreground(false);
    WorkspaceRuntime.pause();
    WorkbenchWindowController.foreground(false);
    ApplicationRuntime.foreground(false);
    CredentialRuntime.foreground(false);
    AppStorage.setOrCreate('workbenchForeground', false);
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    LanguageRuntime.refresh();
    this.updateSystemBarTheme(newConfig.colorMode);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      this.mainWindow = windowStage.getMainWindowSync();
      WorkbenchWindowController.attach(this.mainWindow);
      this.updateSystemBarTheme(this.context.config.colorMode);
    } catch {
      AppDiagnosticsRuntime.record('APP_WINDOW_FAILED');
      hilog.error(DOMAIN, 'NervletSSH', 'Failed to get the main window');
    }

    windowStage.loadContent('pages/Index', (error) => {
      if (error.code) {
        AppDiagnosticsRuntime.record('APP_PAGE_LOAD_FAILED');
        hilog.error(DOMAIN, 'NervletSSH', 'Failed to load Index: %{public}s', JSON.stringify(error));
        return;
      }
      hilog.info(DOMAIN, 'NervletSSH', 'Index loaded');
      LanguageRuntime.attach();
      AppZoomRuntime.attach(windowStage);
    });
  }

  onWindowStageDestroy(): void {
    LanguageRuntime.detach();
    AppZoomRuntime.detach();
    WorkbenchWindowController.detach();
    this.mainWindow = undefined;
  }
}
