import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

/** Props keep loading, errors and retry feedback live within an unchanged parent branch. */
@Component
export struct RemoteReadState {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop loading: boolean = false;
  @Prop error: string = '';
  @Prop empty: string = '';
  onRetry: () => void = (): void => {};

  build() {
    Column({ space: M.spaceXs }) {
      if (this.loading) LoadingProgress().width(M.iconAction).height(M.iconAction)
      Text(this.loading ? this.localized($r('app.string.workspace_reading_remote_data')) : this.error || this.empty)
        .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
        .padding(M.spaceMd).width('100%')
      if (!this.loading && this.error) {
        Button($r('app.string.workspace_reload'), { type: ButtonType.Normal }).height(M.touchSize).fontSize(M.typeCaption)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
          .onClick((): void => this.onRetry())
      }
    }.width('100%').padding({ top: M.spaceLg, bottom: M.spaceLg })
  }
}
