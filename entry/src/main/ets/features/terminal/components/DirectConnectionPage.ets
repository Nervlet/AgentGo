import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { TerminalPane } from './TerminalPane';

/** A connection test or setup terminal; the workbench owns the session and its lifetime. */
@Component
export struct DirectConnectionPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop host: HostProfile = { id: '', name: '', hostname: '', port: 22, username: '', authentication: 'password' };
  @Prop sessionId: string = '';
  /** Opened from connection setup rather than a saved connection's test. */
  @Prop originSetup: boolean = false;
  @Prop ready: boolean = false;
  @Prop closeConfirm: boolean = false;
  onClose: () => void = (): void => {};
  onStay: () => void = (): void => {};
  onLinkProject: () => void = (): void => {};
  onStateChanged: (id: string, state: SshConnectionState) => void = (_id: string, _state: SshConnectionState): void => {};
  onManageCredentials: (id: string, generation: number) => void = (_id: string, _generation: number): void => {};

  build() {
    Column() {
      Row() {
        IconButton({ icon: 'chevron-left', label: this.localized($r('app.string.app_disconnect_and_go_back_122')), onAction: this.onClose })
        Text(this.localized(this.originSetup || this.host.localEnvironment === 'hishell' ?
          $r('app.string.app_temporary_terminal') : $r('app.string.app_connection_test'), this.host.name))
          .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1)
        if (this.originSetup && this.ready) {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.localized($r('app.string.app_link_project_125')), icon: 'link', color: $r('app.color.text_primary'), textSize: 13 })
          }.accessibilityText(this.localized($r('app.string.app_link_project_125'))).constraintSize({ minHeight: ComponentMetrics.touchSize })
            .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.text_primary')).onClick(this.onLinkProject)
        }
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      if (this.closeConfirm) {
        Column({ space: 4 }) {
          Text(this.localized($r('app.string.app_leaving_disconnects_this_temporary_terminal_whether_remote_programs_continue_126'))).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary'))
          Row({ space: 8 }) {
            FormAction({ label: this.localized($r('app.string.app_stay_in_terminal_127')), onAction: this.onStay })
            FormAction({ label: this.localized($r('app.string.app_disconnect_and_go_back_122')), destructive: true, onAction: this.onClose })
          }
        }.width('100%').padding(12)
      }
      TerminalPane({ host: this.host, sessionId: this.sessionId, directory: '~/',
        onStateChanged: this.onStateChanged, onManageCredentials: this.onManageCredentials, onCancelConnection: this.onClose })
        .width('100%').layoutWeight(1)
    }.id('connection-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
