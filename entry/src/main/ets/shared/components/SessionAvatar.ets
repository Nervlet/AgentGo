import { SESSION_AVATAR_TONES } from '../model/SessionAvatar';

// Tinted tiles keep the letter legible in both themes without competing with the title beside it.
const AVATAR_BACKGROUNDS: Resource[] = [$r('app.color.avatar_tone_1_background'), $r('app.color.avatar_tone_2_background'),
  $r('app.color.avatar_tone_3_background'), $r('app.color.avatar_tone_4_background'), $r('app.color.avatar_tone_5_background'),
  $r('app.color.avatar_tone_6_background')];
const AVATAR_FOREGROUNDS: Resource[] = [$r('app.color.avatar_tone_1_foreground'), $r('app.color.avatar_tone_2_foreground'),
  $r('app.color.avatar_tone_3_foreground'), $r('app.color.avatar_tone_4_foreground'), $r('app.color.avatar_tone_5_foreground'),
  $r('app.color.avatar_tone_6_foreground')];

@Component
export struct SessionAvatar {
  @Prop label: string = '';
  @Prop tone: number = 0;
  @Prop avatarSize: number = 32;
  @Prop selected: boolean = false;

  private index(): number { return ((this.tone % SESSION_AVATAR_TONES) + SESSION_AVATAR_TONES) % SESSION_AVATAR_TONES; }

  build() {
    Stack() {
      Text(this.label)
        .fontSize(Math.max(12, Math.round(this.avatarSize * 0.42)))
        .fontWeight(FontWeight.Medium)
        .fontColor(AVATAR_FOREGROUNDS[this.index()])
        .maxLines(1)
        .textAlign(TextAlign.Center)
    }
    .width(this.avatarSize)
    .height(this.avatarSize)
    .borderRadius(Math.round(this.avatarSize * 0.3))
    .backgroundColor(AVATAR_BACKGROUNDS[this.index()])
    .border({ width: this.selected ? 1 : 0, color: AVATAR_FOREGROUNDS[this.index()] })
    .flexShrink(0)
    .accessibilityLevel('no')
  }
}
