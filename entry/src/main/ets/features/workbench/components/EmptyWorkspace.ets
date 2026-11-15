import { WindowHeader } from '../../../shared/components/WindowHeader';
import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { AppBrand } from '../../../shared/components/AppBrand';
import { FormAction } from '../../../shared/components/FormAction';

/** Shown when no session is selected: start a session, then add a connection or a project. */
@Component
export struct EmptyWorkspace {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop hasHosts: boolean = false;
  @Prop setupPending: boolean = false;
  onNewSession: () => void = (): void => {};
  onAddConnection: () => void = (): void => {};
  onAddProject: () => void = (): void => {};
  onResumeSetup: () => void = (): void => {};

  build() {
    Column({ space: 8 }) {
      WindowHeader() {
        AppBrand({ iconSize: 48, textSize: 21, subtitle: this.localized($r('app.string.app_global_assistant_project_agent_102')) })
          .id('empty-workspace-brand').padding({ bottom: 12 })
      }
      Text(this.hasHosts ? this.localized($r('app.string.app_start_a_global_session_or_open_a_project_to_104')) : this.localized($r('app.string.app_start_a_global_session_or_connect_a_machine_to_103')))
        .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary'))
      FormAction({ actionId: 'empty-workspace-action', label: this.localized($r('app.string.app_new_session_105')), icon: 'compose', primary: true,
        onAction: this.onNewSession })
      FormAction({ actionId: 'empty-workspace-project', icon: 'folder-plus', quiet: true,
        label: this.hasHosts ? this.localized($r('app.string.app_add_project_107')) : this.localized($r('app.string.app_add_ssh_connection_106')),
        onAction: (): void => { if (this.hasHosts) this.onAddProject(); else this.onAddConnection(); } })
      if (this.setupPending) {
        FormAction({ actionId: 'empty-workspace-resume', icon: 'edit', quiet: true, label: this.localized($r('app.string.app_continue_setup_108')),
          accessibilityLabel: this.localized($r('app.string.app_continue_unfinished_connection_setup_109')), onAction: this.onResumeSetup })
      }
    }.id('empty-workspace').width('100%').height('100%').padding(16).alignItems(HorizontalAlign.Start)
  }
}
