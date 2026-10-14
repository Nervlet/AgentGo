import { localized } from '../../../shared/i18n/Localization';
import { DiffLine } from '../model/WorkspaceModels';
import { RemoteCodeView } from './RemoteCodeView';
import { RemoteReadState } from './RemoteReadState';

@Component
export struct RemoteDiffPreview {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop lines: DiffLine[] = [];
  @Prop loading: boolean = false;
  @Prop error: string = '';
  @Prop identity: string = '';
  @Prop empty: string = '';
  onRetry: () => void = (): void => {};

  build() {
    Column() {
      if (this.loading || this.error) {
        RemoteReadState({ loading: this.loading, error: this.error, onRetry: (): void => this.onRetry() })
      } else if (this.lines.length === 0 || this.lines.length === 1 && this.lines[0].text === '') {
        RemoteReadState({ empty: this.empty || this.localized($r('app.string.workspace_no_text_diff_to_display')) })
      } else {
        RemoteCodeView({ lines: this.lines, diffMode: true, identity: this.identity }).layoutWeight(1)
      }
    }.width('100%').height('100%')
  }
}
