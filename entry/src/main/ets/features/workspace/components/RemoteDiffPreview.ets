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

  @Prop @Watch('resetLine') lines: DiffLine[] = [];
  @Prop path: string = '';
  @State private selected: number = -1;
  onQuote: (text: string, side: boolean) => void = () => {};

  private resetLine(): void { this.selected = -1; }
  private quote(side: boolean): void {
    const line = this.lines[this.selected];
    if (!line || !this.path || !(line.newLine || line.oldLine)) return;
    this.onQuote(this.path + ':' + (line.newLine || line.oldLine) + '\n' + line.text, side);
  }
  @Prop loading: boolean = false;
  @Prop error: string = '';
  @Prop @Watch('resetLine') identity: string = '';
  @Prop empty: string = '';
  onRetry: () => void = (): void => {};

  build() {
    Column() {
      if (this.loading || this.error) {
        RemoteReadState({ loading: this.loading, error: this.error, onRetry: (): void => this.onRetry() })
      } else if (this.lines.length === 0 || this.lines.length === 1 && this.lines[0].text === '') {
        RemoteReadState({ empty: this.empty || this.localized($r('app.string.workspace_no_text_diff_to_display')) })
      } else {
        RemoteCodeView({ lines: this.lines, diffMode: true, identity: this.identity, canQuote: !!this.path,
          selected: this.selected, onSelect: (index: number) => { this.selected = this.selected === index ? -1 : index; },
          onQuote: (side: boolean) => this.quote(side) }).layoutWeight(1)
      }
    }.width('100%').height('100%')
  }
}
