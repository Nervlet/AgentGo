import { MembershipRuntime } from '../app/MembershipRuntime';
import { ApplicationRuntime } from '../app/ApplicationRuntime';
import { AppAppearanceRuntime } from '../app/AppAppearanceRuntime';
import { RemoteWorkspaceRuntime } from '../features/workspace/service/RemoteWorkspaceRuntime';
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
import { AgentRuntime } from '../core/agent/AgentRuntime';
import { AgentAccountRuntime } from '../core/agent/AgentAccountRuntime';
import { WorkbenchWindowController } from '../app/WorkbenchWindowController';
import { NetworkProxyRuntime } from '../core/network/NetworkProxyRuntime';

const DOMAIN = 0x0000;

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
    AppAppearanceRuntime.configure(this.context);
    MembershipRuntime.configure(this.context);
    NetworkProxyRuntime.configure(this.context);
    if (BuildProfile.DEBUG) {
      webview.WebviewController.setWebDebuggingAccess(true);
    }
    hilog.info(DOMAIN, 'NervletSSH', 'EntryAbility created');
  }

  onDestroy(): void {
    MembershipRuntime.dispose();
    AgentAccountRuntime.cancelCodexLogin();
    ApplicationRuntime.dispose();
    NetworkProxyRuntime.dispose();
    RemoteWorkspaceRuntime.dispose();
    WorkbenchWindowController.detach();
    CredentialRuntime.lock();
    hilog.info(DOMAIN, 'NervletSSH', 'EntryAbility destroyed');
  }

  onForeground(): void {
    MembershipRuntime.foreground(true);
    WorkbenchWindowController.foreground(true);
    ApplicationRuntime.foreground(true);
    CredentialRuntime.foreground(true);
    AppStorage.setOrCreate('workbenchForeground', true);
  }

  onBackground(): void {
    MembershipRuntime.foreground(false);
    RemoteWorkspaceRuntime.pause();
    WorkbenchWindowController.foreground(false);
    ApplicationRuntime.foreground(false);
    CredentialRuntime.foreground(false);
    AppStorage.setOrCreate('workbenchForeground', false);
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    this.updateSystemBarTheme(newConfig.colorMode);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      this.mainWindow = windowStage.getMainWindowSync();
      WorkbenchWindowController.attach(this.mainWindow);
      this.updateSystemBarTheme(this.context.config.colorMode);
    } catch {
      hilog.error(DOMAIN, 'NervletSSH', 'Failed to get the main window');
    }

    windowStage.loadContent('pages/Index', (error) => {
      if (error.code) {
        hilog.error(DOMAIN, 'NervletSSH', 'Failed to load Index: %{public}s', JSON.stringify(error));
        return;
      }
      hilog.info(DOMAIN, 'NervletSSH', 'Index loaded');
    });
  }

  onWindowStageDestroy(): void {
    WorkbenchWindowController.detach();
    this.mainWindow = undefined;
  }
}
