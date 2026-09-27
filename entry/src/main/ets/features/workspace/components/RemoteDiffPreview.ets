import { DiffLine } from '../model/RemoteWorkspaceModels';
import { RemoteCodeView } from './RemoteCodeView';
import { RemoteReadState } from './RemoteReadState';

@Component
export struct RemoteDiffPreview {
  @Prop lines: DiffLine[] = [];
  @Prop loading: boolean = false;
  @Prop error: string = '';
  @Prop identity: string = '';
  onRetry: () => void = (): void => {};

  build() {
    Column() {
      if (this.loading || this.error) {
        RemoteReadState({ loading: this.loading, error: this.error, onRetry: (): void => this.onRetry() })
      } else if (this.lines.length === 0 || this.lines.length === 1 && this.lines[0].text === '') {
        RemoteReadState({ empty: '没有可显示的文本差异' })
      } else {
        RemoteCodeView({ lines: this.lines, diffMode: true, identity: this.identity }).layoutWeight(1)
      }
    }.width('100%').height('100%')
  }
}
