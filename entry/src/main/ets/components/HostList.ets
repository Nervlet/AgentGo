import { HostProfile } from '../model/HostProfile';

@Component
export struct HostList {
  @Prop hosts: HostProfile[] = [];
  @Link selectedHostId: string;
  onAddHost: () => void = (): void => {};

  @Builder
  private hostRow(host: HostProfile) {
    Row({ space: 12 }) {
      Column() {
        Text('>_')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.accent_color'))
      }
      .width(38)
      .height(38)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.raised_background'))
      .borderRadius(11)

      Column({ space: 2 }) {
        Text(host.name)
          .width('100%')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${host.username}@${host.hostname}:${host.port}`)
          .width('100%')
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(12)
    .borderRadius(13)
    .backgroundColor(this.selectedHostId === host.id ? $r('app.color.selected_background') : Color.Transparent)
    .onClick(() => {
      this.selectedHostId = host.id;
    })
  }

  build() {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text('NERVLET')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.accent_color'))
            .letterSpacing(1.6)
          Text('SSH')
            .fontSize(25)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('+')
          .width(38)
          .height(38)
          .fontSize(24)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.selected_background'))
          .onClick(() => this.onAddHost())
      }
      .width('100%')
      .padding({ left: 18, right: 14, top: 20, bottom: 16 })

      Text('HOSTS')
        .width('100%')
        .padding({ left: 18, right: 18, top: 8, bottom: 8 })
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_muted'))
        .letterSpacing(1.2)

      List({ space: 4 }) {
        ForEach(this.hosts, (host: HostProfile) => {
          ListItem() {
            this.hostRow(host)
          }
        }, (host: HostProfile) => host.id)
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 8, right: 8 })

      Row({ space: 10 }) {
        Text('●')
          .fontSize(10)
          .fontColor($r('app.color.warning_color'))
        Text('SSH backend pending')
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      }
      .width('100%')
      .padding(18)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.panel_background'))
  }
}
