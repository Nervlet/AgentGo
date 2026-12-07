import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct ComposerCard {
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @Prop focused: boolean = false;
  @Prop cardId: string = 'composer-input-card';
  @BuilderParam content: () => void;

  build() {
    Column({ space: 0 }) {
      this.content()
    }.width('100%').id(this.cardId).borderRadius(M.composerCardRadius)
      .backgroundColor($r('app.color.composer_background'))
      .border({ width: 0.75, color: this.focused ? this.accent : $r('app.color.component_border'), radius: M.composerCardRadius })
      .shadow({ radius: 18, color: $r('app.color.component_shadow'), offsetY: 4 })
  }
}
