@Component
export struct WorkbenchIcon {
  @Prop name: string = 'terminal';
  @Prop iconSize: number = 18;
  @Prop strokeWidth: number = 1.7;
  @Prop color: ResourceColor = $r('app.color.text_secondary');
  @State private density: number = 1;
  private densityListener = (): void => { this.refreshDensity(); };

  aboutToAppear(): void {
    this.refreshDensity();
    this.getUIContext().getUIObserver().on('densityUpdate', this.densityListener);
  }

  aboutToDisappear(): void {
    this.getUIContext().getUIObserver().off('densityUpdate', this.densityListener);
  }

  private refreshDensity(): void { this.density = this.getUIContext().vp2px(1); }
  private pathScale(): number { return this.iconSize * this.density / 24; }

  private glyphPath(): string {
    switch (this.name) {
      case 'eye': return 'M2 12 C6 3 18 3 22 12 C18 21 6 21 2 12 Z M12 9 A3 3 0 1 1 12 15 A3 3 0 1 1 12 9';
      case 'eye-off': return 'M3 3 L21 21 M9 5.5 C14 4 19 7 22 12 C21 14 20 15 18 16 M6 6 C4 8 3 10 2 12 C6 19 12 21 17 18 M10 10 A3 3 0 0 0 14 14';
      case 'alert': return 'M12 3 L22 21 H2 Z M12 9 V14 M12 17 V17.2';
      case 'sun': return 'M12 7 A5 5 0 1 1 12 17 A5 5 0 1 1 12 7 M12 1 V3 M12 21 V23 M1 12 H3 M21 12 H23 M4 4 L6 6 M18 18 L20 20 M4 20 L6 18 M18 6 L20 4';
      case 'moon': return 'M20.5 14 A9 9 0 1 1 10 3 A7 7 0 0 0 20.5 14 Z';
      case 'palette': return 'M12 3 A9 9 0 1 0 12 21 H14 Q17 21 15 18 Q13 15 17 15 H18 Q22 15 21 10 Q20 3 12 3 M7 9 H7.1 M10 6 H10.1 M15 6 H15.1 M18 10 H18.1';
      case 'bug': return 'M8 9 V7 A4 4 0 0 1 16 7 V9 M7 9 H17 V16 A5 5 0 0 1 7 16 Z M12 9 V21 M3 10 H7 M17 10 H21 M3 16 H7 M17 16 H21 M5 5 L8 8 M19 5 L16 8';
      case 'chat': return 'M4 3 H20 Q21 3 21 4 V16 Q21 17 20 17 H9 L4 21 V17 H3 V4 Q3 3 4 3 M7 8 H17 M7 12 H14';
      case 'layout': return 'M5 3 H19 Q21 3 21 5 V19 Q21 21 19 21 H5 Q3 21 3 19 V5 Q3 3 5 3 Z M3 9 H21 M9 9 V21';
      case 'panel-left': return 'M4 3 H20 Q21 3 21 4 V20 Q21 21 20 21 H4 Q3 21 3 20 V4 Q3 3 4 3 M9 3 V21';
      case 'panel-right-close': return 'M4 3 H20 Q21 3 21 4 V20 Q21 21 20 21 H4 Q3 21 3 20 V4 Q3 3 4 3 M14 3 V21 M6 9 L9 12 L6 15';
      case 'panel-right': return 'M4 3 H20 Q21 3 21 4 V20 Q21 21 20 21 H4 Q3 21 3 20 V4 Q3 3 4 3 M15 3 V21';
      case 'mic': return 'M9 5 A3 3 0 0 1 15 5 V11 A3 3 0 0 1 9 11 Z M5 10 V11 A7 7 0 0 0 19 11 V10 M12 18 V22 M8 22 H16';
      case 'send': return 'M12 20 V4 M5 11 L12 4 L19 11';
      case 'return': return 'M20 5 V12 Q20 15 17 15 H4 M9 10 L4 15 L9 20';
      case 'exit': return 'M9 4 H4 V20 H9 M14 8 L18 12 L14 16 M8 12 H18';
      case 'minus': return 'M4 12 H20';
      case 'edit': return 'M14 5 L19 10 M4 20 L5 15 L16 4 Q17 3 18 4 L20 6 Q21 7 20 8 L9 19 Z M13 20 H21';
      case 'archive': return 'M3 4 H21 V9 H3 Z M5 9 V21 H19 V9 M9 13 H15';
      case 'pin': return 'M8 3 H16 M9 3 V9 L6 14 V16 H18 V14 L15 9 V3 M12 16 V22';
      case 'unpin': return 'M8 3 H16 M9 3 V9 L6 14 V16 H18 V14 L15 9 V3 M12 16 V22 M3 3 L21 21';
      case 'trash': return 'M3 6 H21 M9 6 V3 H15 V6 M5 6 L6 21 H18 L19 6 M10 10 V17 M14 10 V17';
      case 'refresh': return 'M20 4 V9 H15 M20 9 A8 8 0 0 0 6 5 M4 20 V15 H9 M4 15 A8 8 0 0 0 18 19';
      case 'copy': return 'M10 8 H19 Q21 8 21 10 V19 Q21 21 19 21 H10 Q8 21 8 19 V10 Q8 8 10 8 Z M16 8 V5 Q16 3 14 3 H5 Q3 3 3 5 V14 Q3 16 5 16 H8';
      case 'key': return 'M7.5 10 A5.5 5.5 0 1 1 7.5 21 A5.5 5.5 0 1 1 7.5 10 M11.4 11.6 L21 2 M15.5 7.5 L18 10 M18.5 4.5 L21 7';
      case 'lock': return 'M7 10 V7 A5 5 0 0 1 17 7 V10 M5 10 H19 V21 H5 Z M12 14 V17';
      case 'download': return 'M12 3 V15 M7 10 L12 15 L17 10 M4 16 V21 H20 V16';
      case 'upload': return 'M12 16 V4 M7 9 L12 4 L17 9 M4 16 V21 H20 V16';
      case 'ports':
      case 'link': return 'M10 13 C12 15 15 15 17 13 L20 10 C22 8 22 5 20 3 C18 1 15 1 13 3 L10 6 M14 11 C12 9 9 9 7 11 L4 14 C2 16 2 19 4 21 C6 23 9 23 11 21 L14 18';
      case 'unlink': return 'M18.8 12.3 L20.6 10.5 A4.5 4.5 0 0 0 14.2 4.2 L12.5 5.9 M5.2 11.7 L3.4 13.5 A4.5 4.5 0 0 0 9.8 19.8 L11.5 18.1 M8 2 V5 M2 8 H5 M16 19 V22 M19 16 H22';
      case 'history': return 'M3 3 V9 H9 M3 9 A9 9 0 1 1 4 18 M12 7 V12 L16 15';
      case 'search': return 'M10 3 A7 7 0 1 1 10 17 A7 7 0 1 1 10 3 M15 15 L21 21';
      case 'stop': return 'M8 6 H16 Q18 6 18 8 V16 Q18 18 16 18 H8 Q6 18 6 16 V8 Q6 6 8 6 Z';
      case 'play': return 'M6 3 L21 12 L6 21 Z';
      case 'plus': return 'M12 4 V20 M4 12 H20';
      case 'close': return 'M6 6 L18 18 M6 18 L18 6';
      case 'chevron-up': return 'M5 15 L12 8 L19 15';
      case 'chevron-down': return 'M5 9 L12 16 L19 9';
      case 'chevron-left': return 'M15 5 L8 12 L15 19';
      case 'chevron-right': return 'M9 5 L16 12 L9 19';
      case 'terminal': return 'M4 5 L10 11 L4 17 M12 19 H20';
      case 'diff': return 'M14 3 H7 Q5 3 5 5 V19 Q5 21 7 21 H17 Q19 21 19 19 V8 Z M14 3 V8 H19 M9 12 H15 M12 9 V15 M9 18 H15';
      case 'fork': return 'M6 2 A2 2 0 1 1 6 6 A2 2 0 1 1 6 2 M6 6 V18 M6 18 A2 2 0 1 1 6 22 A2 2 0 1 1 6 18 M18 2 A2 2 0 1 1 18 6 A2 2 0 1 1 18 2 M18 6 V8 Q18 13 12 13 H6';
      case 'git': return 'M6 2 A2 2 0 1 1 6 6 A2 2 0 1 1 6 2 M6 6 V10 M6 10 A2 2 0 1 1 6 14 A2 2 0 1 1 6 10 M6 14 V18 M6 18 A2 2 0 1 1 6 22 A2 2 0 1 1 6 18 M18 3 A2 2 0 1 1 18 7 A2 2 0 1 1 18 3 M18 7 V8 Q18 12 14 12 H8';
      case 'tree': return 'M4.5 2.5 H7.5 Q9 2.5 9 4 V5.5 Q9 7 7.5 7 H4.5 Q3 7 3 5.5 V4 Q3 2.5 4.5 2.5 Z M6 7 V18 Q6 19 7 19 H13 M6 12 H13 M14.5 10 H19.5 Q21 10 21 11.5 V12.5 Q21 14 19.5 14 H14.5 Q13 14 13 12.5 V11.5 Q13 10 14.5 10 Z M14.5 17 H19.5 Q21 17 21 18.5 V19.5 Q21 21 19.5 21 H14.5 Q13 21 13 19.5 V18.5 Q13 17 14.5 17 Z';
      case 'image': return 'M6 3 H18 Q20 3 20 5 V19 Q20 21 18 21 H6 Q4 21 4 19 V5 Q4 3 6 3 Z M4 16 L9 11 L13 15 L16 12 L20 16 M16 6 A1 1 0 1 1 16 8 A1 1 0 1 1 16 6';
      case 'command': return 'M9 9 H15 V15 H9 Z M9 9 H6 A3 3 0 1 1 9 6 V9 M15 9 V6 A3 3 0 1 1 18 9 H15 M15 15 H18 A3 3 0 1 1 15 18 V15 M9 15 V18 A3 3 0 1 1 6 15 H9';
      case 'skill': return 'M12 2 L15 8 L22 9 L17 14 L18 21 L12 18 L6 21 L7 14 L2 9 L9 8 Z';
      case 'file': return 'M14 3 H7 Q5 3 5 5 V19 Q5 21 7 21 H18 Q20 21 20 19 V9 Z M14 3 V9 H20 M8 13 H16 M8 17 H14';
      case 'home': return 'M3 10 L12 3 L21 10 M5 9 V21 H10 V14 H14 V21 H19 V9';
      case 'folder-plus': return 'M3 6 H10 L12 9 H21 V20 H3 Z M12 11 V18 M8.5 14.5 H15.5';
      case 'compose': return 'M10 3 H7 Q3 3 3 7 V17 Q3 21 7 21 H17 Q21 21 21 17 V14 M9 15 L10 11 L18 3 Q19.5 1.5 21 3 Q22.5 4.5 21 6 L13 14 Z M17 4 L20 7';
      case 'session-start': return 'M12 3 C15 1 19 4 19 7 C23 9 23 14 20 16 C20 20 15 23 12 20 C8 23 3 20 4 16 C1 13 2 8 5 7 C5 3 9 1 12 3 Z M8 9 L10 12 L8 15 M13 15 H17';
      case 'chat-plus': return 'M4 3 H20 Q21 3 21 4 V16 Q21 17 20 17 H9 L4 21 V17 H3 V4 Q3 3 4 3 M12 6 V14 M8 10 H16';
      case 'folder': return 'M3 7 Q3 5 5 5 H9 L11 8 H19 Q21 8 21 10 V18 Q21 20 19 20 H5 Q3 20 3 18 Z';
      case 'folder-open': return 'M3 20 V6 H10 L12 9 H20 V12 M3 20 H19 L22 12 H7 Z';
      case 'shield': return 'M12 3 L20 6 V12 Q20 18 12 22 Q4 18 4 12 V6 Z M8 12 L11 15 L16 9';
      case 'check': return 'M4 12 L9 17 L20 6';
      case 'circle': return 'M12 3 A9 9 0 1 1 12 21 A9 9 0 1 1 12 3';
      case 'at': return 'M16 8 V15 Q16 18 19 16 Q22 14 21 10 A9 9 0 1 0 15 21 M16 11 A4 4 0 1 0 16 12';
      case 'agent': return 'M12 2 L14 9 L21 12 L14 14 L12 22 L10 14 L3 12 L10 9 Z';
      case 'expand': return 'M4 9 V4 H9 M15 4 H20 V9 M20 15 V20 H15 M9 20 H4 V15';
      case 'collapse': return 'M9 4 V9 H4 M20 9 H15 V4 M15 20 V15 H20 M4 15 H9 V20';
      case 'settings': return 'M9 3 H15 L16 6 L19 7 L21 10 L19 12 L21 14 L19 17 L16 18 L15 21 H9 L8 18 L5 17 L3 14 L5 12 L3 10 L5 7 L8 6 Z M12 8 A4 4 0 1 1 12 16 A4 4 0 1 1 12 8';
      case 'server': return 'M5 3 H19 Q21 3 21 5 V8 Q21 10 19 10 H5 Q3 10 3 8 V5 Q3 3 5 3 Z M5 14 H19 Q21 14 21 16 V19 Q21 21 19 21 H5 Q3 21 3 19 V16 Q3 14 5 14 Z M7 6.5 H7.01 M7 17.5 H7.01';
      case 'device': return 'M6 6 H18 V18 H6 Z M9 9 H15 V15 H9 Z M9 3 V6 M15 3 V6 M9 18 V21 M15 18 V21 M3 9 H6 M3 15 H6 M18 9 H21 M18 15 H21';
      case 'phone': return 'M7 2 H17 Q19 2 19 4 V20 Q19 22 17 22 H7 Q5 22 5 20 V4 Q5 2 7 2 M9 5 H15 M10 19 H14';
      case 'server-collapsed': return 'M3 3 H21 V21 H3 Z M3 12 H21 M6 7 H7 M6 16 H7';
      case 'user': return 'M12 3.5 A4 4 0 1 1 12 11.5 A4 4 0 1 1 12 3.5 M4.5 20.5 V19.5 Q4.5 15 9 15 H15 Q19.5 15 19.5 19.5 V20.5';
      case 'plug': return 'M9 2.5 V7 M15 2.5 V7 M7 7 H17 Q18 7 18 8 V10.5 Q18 16 12 16 Q6 16 6 10.5 V8 Q6 7 7 7 Z M12 16 V21.5';
      case 'globe': return 'M12 3 A9 9 0 1 1 12 21 A9 9 0 1 1 12 3 M3 12 H21 M12 3 C8.5 7 8.5 17 12 21 M12 3 C15.5 7 15.5 17 12 21';
      case 'box': return 'M12 3 L20 7.5 V16.5 L12 21 L4 16.5 V7.5 Z M4 7.5 L12 12 L20 7.5 M12 12 V21';
      case 'browser': return 'M4 4 H20 Q21 4 21 5 V19 Q21 20 20 20 H4 Q3 20 3 19 V5 Q3 4 4 4 Z M3 9 H21 M6 6.5 H6.1 M9 6.5 H9.1';
      case 'puzzle': return 'M5.5 7 H9 A2.5 2.5 0 1 1 14 7 H16.5 Q18 7 18 8.5 V10.5 A2.5 2.5 0 1 1 18 15.5 V18.5 Q18 20 16.5 20 H5.5 Q4 20 4 18.5 V8.5 Q4 7 5.5 7 Z';
      case 'more': return 'M4 11 A1 1 0 1 1 4 13 A1 1 0 1 1 4 11 M12 11 A1 1 0 1 1 12 13 A1 1 0 1 1 12 11 M20 11 A1 1 0 1 1 20 13 A1 1 0 1 1 20 11';
      default: return 'M4 5 L10 11 L4 17 M12 19 H20';
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Path().commands(this.glyphPath())
        .width('24px').height('24px')
        .fill(Color.Transparent).stroke(this.color).strokeWidth(this.strokeWidth + 'px')
        .strokeLineCap(LineCapStyle.Round).strokeLineJoin(LineJoinStyle.Round)
        // Scale the complete px path, including its stroke, whenever this UI context changes density.
        // Shape.viewPort caches its initial transform and can leave the glyph stale after window zoom.
        .scale({ x: this.pathScale(), y: this.pathScale(), centerX: 0, centerY: 0 })
    }
    .width(this.iconSize).height(this.iconSize).accessibilityLevel('no')
  }
}
