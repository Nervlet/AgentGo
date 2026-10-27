@Component
export struct SessionAvatar {
  @Prop label: string = '';
  @Prop color: string = '#D8915A';
  @Prop avatarSize: number = 32;
  @Prop selected: boolean = false;

  build() {
    Stack() {
      Text(this.label)
        .fontSize(Math.max(11, Math.round(this.avatarSize * 0.4)))
        .fontWeight(FontWeight.Medium)
        .fontColor('#FFFFFF')
        .maxLines(1)
        .textAlign(TextAlign.Center)
    }
    .width(this.avatarSize)
    .height(this.avatarSize)
    .borderRadius(this.avatarSize / 2)
    .backgroundColor(this.color)
    .border({ width: this.selected ? 1.5 : 0, color: '#66FFFFFF' })
    .flexShrink(0)
    .accessibilityLevel('no')
  }
}
