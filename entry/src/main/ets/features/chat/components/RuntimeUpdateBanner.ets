import { localized } from '../../../shared/i18n/Localization';
import { RuntimeUpdateView } from '../../../core/agent/RemoteRuntimeUpdates';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';

/** Update state is independent of the conversation's connection, execution and stop controls. */
@Component
export struct RuntimeUpdateBanner {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop update: RuntimeUpdateView;
  onRetry: () => void = (): void => {};
  @Prop canStop: boolean = false;
  onStop: () => void = (): void => {};
  private message(): string {
    this.appLanguageRevision;
    if (this.update.phase === 'error') return localized($r('app.string.agent_runtime_background_error'));
    if (this.update.phase === 'paused') return localized($r('app.string.agent_runtime_background_paused'));
    if (this.update.phase === 'switching') return localized($r('app.string.agent_runtime_background_switching'));
    if (this.update.legacy) return localized($r('app.string.agent_runtime_background_legacy'));
    if (this.update.phase === 'waiting') return localized($r('app.string.agent_runtime_background_waiting'));
    return localized($r('app.string.agent_runtime_background_preparing'));
  }
  private detail(): string {
    this.appLanguageRevision;
    if (this.update.phase === 'error') return this.update.errorResource ? localized(this.update.errorResource) : this.update.error;
    if (this.update.phase !== 'waiting') return '';
    if (this.update.blockedTitles.length)
      return localized($r('app.string.agent_runtime_waiting_chats'), this.update.blockedTitles.join(' / '));
    if (this.update.commandJobs > 0) return localized($r('app.string.agent_runtime_waiting_commands'), this.update.commandJobs);
    return localized($r('app.string.agent_runtime_waiting_other_work'));
  }
  build() {
    Row({ space: M.spaceSm }) {
      Column({ space: M.spaceXs }) {
        Text(this.message()).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
        if (this.detail()) Text(this.detail()).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.canStop && (this.update.phase === 'waiting' || this.update.phase === 'preparing'))
        FormAction({ actionId: 'runtime-update-stop-task', quiet: true,
          label: localized($r('app.string.chat_stop_current_remote_task')), onAction: this.onStop })
      if (this.update.phase === 'error') FormAction({ actionId: 'runtime-update-retry', quiet: true,
        label: localized($r('app.string.agent_runtime_retry_update')), onAction: this.onRetry })
    }.id('agent-runtime-update').width('100%').padding(M.spaceSm).backgroundColor($r('app.color.component_inset'))
      .alignItems(VerticalAlign.Center)
  }
}
