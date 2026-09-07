import { HostProfile } from '../model/HostProfile';
import { ProjectProfile, ProjectLocation, bindProjectLocation } from '../model/WorkbenchModels';
import { WorkbenchIcon } from './WorkbenchIcon';

@Component
export struct ProjectEditor {
  @Prop project: ProjectProfile;
  @Prop hosts: HostProfile[];
  onSave: (project: ProjectProfile) => void = (): void => {};
  @State private name: string = '';
  @State private locations: ProjectLocation[] = [];
  @State private defaultId: string = '';
  @State private hostId: string = '';
  @State private directory: string = '';
  @State private label: string = '';
  @State private error: string = '';

  aboutToAppear(): void {
    this.name = this.project.name;
    this.locations = this.project.locations.slice();
    this.defaultId = this.project.defaultLocationId;
    this.hostId = this.hosts[0]?.id ?? '';
  }

  private hostName(id: string): string {
    return this.hosts.find((host: HostProfile) => host.id === id)?.name ?? '选择 SSH 连接';
  }

  private draft(): ProjectProfile {
    return { id: this.project.id, name: this.name.trim(), isDemo: this.project.isDemo,
      locations: this.locations.slice(), defaultLocationId: this.defaultId };
  }

  private addLocation(): void {
    const host: HostProfile | undefined = this.hosts.find((item: HostProfile) => item.id === this.hostId);
    if (!host) { this.error = '请选择 SSH 连接'; return; }
    try {
      const updated: ProjectProfile = bindProjectLocation(this.draft(), host, this.directory, this.label);
      if (updated.locations.length === this.locations.length) { this.error = '这个主机和目录已经绑定'; return; }
      this.locations = updated.locations; this.defaultId = updated.defaultLocationId;
      this.directory = ''; this.label = ''; this.error = '';
    } catch (error) { this.error = (error as Error).message; }
  }

  @Builder
  private hostsMenu() {
    Menu() {
      ForEach(this.hosts, (host: HostProfile) => {
        MenuItem({ content: host.name + (host.isDemo ? ' · 示例' : '') }).onClick((): void => { this.hostId = host.id; })
      }, (host: HostProfile) => host.id)
    }
  }

  @Builder
  private field(id: string, label: string, value: string, placeholder: string, changed: (value: string) => void) {
    Column({ space: 4 }) {
      Text(label).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: value, placeholder: placeholder }).id(id).height(44).fontSize(14).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_muted')).onChange(changed)
    }.width('100%')
  }

  build() {
    Column({ space: 10 }) {
      this.field('project-name', 'Project 名称', this.name, '例如 Nervlet', (value: string): void => { this.name = value; })
      Text('运行位置 · 点击设为默认').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      if (this.locations.length === 0) {
        Text('为项目绑定一个 SSH 主机和目录，即可创建会话。').fontSize(12)
          .fontColor($r('app.color.text_muted')).width('100%')
      }
      ForEach(this.locations, (location: ProjectLocation) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            WorkbenchIcon({ name: 'server', iconSize: 17 })
            Column({ space: 3 }) {
              Text(this.hostName(location.hostId) + ' · ' + location.label).fontSize(13)
                .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(location.directory).fontSize(11).fontColor($r('app.color.text_secondary'))
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if (this.defaultId === location.id) {
              Text('默认').fontSize(11).fontColor($r('app.color.text_secondary'))
              WorkbenchIcon({ name: 'check', iconSize: 15 })
            }
          }.width('100%').padding(10)
        }.id('project-location-' + location.id).width('100%').constraintSize({ minHeight: 48 }).padding(0).borderRadius(8)
          .backgroundColor(this.defaultId === location.id ? $r('app.color.selected_background') : $r('app.color.raised_background'))
          .onClick((): void => { this.defaultId = location.id; })
      }, (location: ProjectLocation) => location.id)
      Divider().color($r('app.color.divider_color'))
      Text('绑定另一个运行位置').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          WorkbenchIcon({ name: 'server', iconSize: 17 })
          Text(this.hostName(this.hostId)).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
          WorkbenchIcon({ name: 'chevron-down', iconSize: 14 })
        }.width('100%').padding(10)
      }.id('project-host').height(44).width('100%').padding(0).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).bindMenu(this.hostsMenu)
      this.field('project-directory', '远程目录', this.directory, '~/projects/my-app', (value: string): void => { this.directory = value; })
      this.field('project-location-label', '位置名称（可选）', this.label, '例如 前端、API、测试环境', (value: string): void => { this.label = value; })
      Button('添加位置', { type: ButtonType.Normal }).id('project-add-location').height(44).width('100%').borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
        .enabled(this.directory.trim().length > 0).onClick((): void => this.addLocation())
      if (this.error) Text(this.error).fontSize(12).fontColor($r('app.color.error_color')).width('100%')
      Text('默认位置用于新会话，已有会话继续使用原来的机器和目录。').fontSize(11)
        .fontColor($r('app.color.text_muted')).width('100%')
      Button('保存项目', { type: ButtonType.Normal }).id('project-save').width('100%').height(44).borderRadius(8)
        .backgroundColor($r('app.color.accent_color')).fontColor($r('app.color.accent_content'))
        .enabled(this.name.trim().length > 0 && this.locations.length > 0)
        .onClick((): void => this.onSave(this.draft()))
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }
}
