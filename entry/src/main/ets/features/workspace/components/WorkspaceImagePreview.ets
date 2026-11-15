import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { FormAction } from '../../../shared/components/FormAction';

@Component
export struct WorkspaceImagePreview {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop @Watch('reset') source: string = '';
  @Prop name: string = '';
  onRetry: () => void = (): void => {};
  @State private failed: boolean = false;
  @State private loading: boolean = true;
  private reset(): void { this.failed = false; this.loading = true; }
  private text(resource: Resource): string { this.appLanguageRevision; return localized(resource); }
  build() {
    Stack() {
      if (!this.failed) {
        Image(this.source).id('workspace-image-content').width('100%').height('100%').objectFit(ImageFit.Contain)
          .draggable(false).accessibilityText(this.name)
          .onComplete((): void => { this.loading = false; })
          .onError((): void => { this.loading = false; this.failed = true; })
      }
      if (this.loading) LoadingProgress().id('workspace-image-loading').width(M.spaceXl).height(M.spaceXl)
      if (this.failed) {
        Column({ space: M.spaceSm }) {
          FormFeedback({ message: this.text($r('app.string.workspace_image_preview_failed')), error: true })
          FormAction({ label: this.text($r('app.string.workspace_reload')), quiet: true, onAction: this.onRetry })
        }.id('workspace-image-error').width('100%').padding(M.spaceMd)
      }
    }.id('workspace-image-preview').width('100%').height('100%')
      .backgroundColor($r('app.color.component_inset'))
  }
}
