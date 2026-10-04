import { emptyVoiceLevels } from '../model/VoiceInputWaveform';

@Component
export struct VoiceInputWaveform {
  @Prop levels: number[] = emptyVoiceLevels();
  @Prop color: ResourceColor = $r('app.color.text_secondary');
  private readonly bars: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
    16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30];

  private barHeight(index: number): number {
    const distance = Math.abs(index - 15);
    const sample = this.levels[Math.max(0, this.levels.length - 1 - distance)] ?? 0;
    // Fresh sound appears in the centre and travels outwards, tapering at the edges.
    return 2 + sample * 24 * (1 - distance / 18);
  }

  build() {
    Row({ space: 1.5 }) {
      ForEach(this.bars, (index: number) => {
        // Read the live prop inside barHeight so mounted bars keep responding to new samples.
        Rect().id('voice-level-' + index.toString()).width(1.5).height(this.barHeight(index)).radius(0.75)
          .fill(this.color).animation({ duration: 100, curve: Curve.EaseOut })
      }, (index: number) => index.toString())
    }.id('voice-input-waveform').width(92).height(28).justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center).clip(true).accessibilityLevel('no-hide-descendants')
  }
}
