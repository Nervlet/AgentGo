import { LanguageRuntime } from '../app/LanguageRuntime';
import { ApplicationRuntime } from '../app/ApplicationRuntime';
import { AppAppearanceRuntime } from '../app/AppAppearanceRuntime';
import { AppZoomRuntime } from '../app/AppZoomRuntime';
import { WorkspaceRuntime } from '../features/workspace/service/WorkspaceRuntime';
import {
  Configuration,
  ConfigurationConstant,
  UIAbility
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

  onCreate(): void {
    LanguageRuntime.configure(this.context);
    AppAppearanceRuntime.configure(this.context);
    AppZoomRuntime.configure(this.context);
    NetworkProxyRuntime.configure(this.context);
    if (BuildProfile.DEBUG) {
      webview.WebviewController.setWebDebuggingAccess(true);
    }
    hilog.info(DOMAIN, 'NervletSSH', 'EntryAbility created');
  }

  onDestroy(): void {
    LanguageRuntime.detach();
    AgentAccountRuntime.cancelCodexLogin();
    ApplicationRuntime.dispose();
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
    AppZoomRuntime.refreshDisplay();
    WorkbenchWindowController.foreground(true);
    ApplicationRuntime.foreground(true);
    CredentialRuntime.foreground(true);
    AppStorage.setOrCreate('workbenchForeground', true);
  }

  onBackground(): void {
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
      hilog.error(DOMAIN, 'NervletSSH', 'Failed to get the main window');
    }

    windowStage.loadContent('pages/Index', (error) => {
      if (error.code) {
        hilog.error(DOMAIN, 'NervletSSH', 'Failed to load Index: %{public}s', JSON.stringify(error));
        return;
      }
      hilog.info(DOMAIN, 'NervletSSH', 'Index loaded');
      LanguageRuntime.attach();
      AppZoomRuntime.attach(windowStage);
      WorkbenchWindowController.contentReady();
    });
  }

  onWindowStageDestroy(): void {
    LanguageRuntime.detach();
    AppZoomRuntime.detach();
    WorkbenchWindowController.detach();
    this.mainWindow = undefined;
  }
}
