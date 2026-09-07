@Component
export struct WorkbenchIcon {
  @Prop name: string = 'terminal';
  @Prop iconSize: number = 18;
  @Prop color: ResourceColor = $r('app.color.text_secondary');

  private glyphPath(): string {
    switch (this.name) {
      case 'panel-left': return 'M4 3 H20 Q21 3 21 4 V20 Q21 21 20 21 H4 Q3 21 3 20 V4 Q3 3 4 3 M9 3 V21';
      case 'panel-right-close': return 'M4 3 H20 Q21 3 21 4 V20 Q21 21 20 21 H4 Q3 21 3 20 V4 Q3 3 4 3 M14 3 V21 M6 9 L9 12 L6 15';
      case 'panel-right': return 'M4 3 H20 Q21 3 21 4 V20 Q21 21 20 21 H4 Q3 21 3 20 V4 Q3 3 4 3 M15 3 V21';
      case 'mic': return 'M9 5 A3 3 0 0 1 15 5 V11 A3 3 0 0 1 9 11 Z M5 10 V11 A7 7 0 0 0 19 11 V10 M12 18 V22 M8 22 H16';
      case 'send': return 'M12 20 V4 M5 11 L12 4 L19 11';
      case 'return': return 'M20 5 V12 Q20 15 17 15 H4 M9 10 L4 15 L9 20';
      case 'exit': return 'M9 4 H4 V20 H9 M14 8 L18 12 L14 16 M8 12 H18';
      case 'plus': return 'M12 4 V20 M4 12 H20';
      case 'close': return 'M6 6 L18 18 M6 18 L18 6';
      case 'chevron-up': return 'M5 15 L12 8 L19 15';
      case 'chevron-down': return 'M5 9 L12 16 L19 9';
      case 'chevron-left': return 'M15 5 L8 12 L15 19';
      case 'chevron-right': return 'M9 5 L16 12 L9 19';
      case 'terminal': return 'M4 5 L10 11 L4 17 M12 19 H20';
      case 'diff': return 'M5 3 H14 L19 8 V21 H5 Z M14 3 V8 H19 M9 12 H15 M12 9 V15 M9 18 H15';
      case 'git': return 'M6 2 A2 2 0 1 1 6 6 A2 2 0 1 1 6 2 M6 6 V10 M6 10 A2 2 0 1 1 6 14 A2 2 0 1 1 6 10 M6 14 V18 M6 18 A2 2 0 1 1 6 22 A2 2 0 1 1 6 18 M18 3 A2 2 0 1 1 18 7 A2 2 0 1 1 18 3 M18 7 V8 Q18 12 14 12 H8';
      case 'tree': return 'M4 3 H10 V8 H4 Z M14 15 H21 V21 H14 Z M4 8 V18 H14 M10 5 H17 V15';
      case 'file': return 'M5 3 H14 L20 9 V21 H5 Z M14 3 V9 H20 M8 13 H16 M8 17 H14';
      case 'folder': return 'M3 6 H10 L12 9 H21 V20 H3 Z';
      case 'shield': return 'M12 3 L20 6 V12 Q20 18 12 22 Q4 18 4 12 V6 Z M8 12 L11 15 L16 9';
      case 'check': return 'M4 12 L9 17 L20 6';
      case 'at': return 'M16 8 V15 Q16 18 19 16 Q22 14 21 10 A9 9 0 1 0 15 21 M16 11 A4 4 0 1 0 16 12';
      case 'agent': return 'M12 2 L14 9 L21 12 L14 14 L12 22 L10 14 L3 12 L10 9 Z';
      case 'expand': return 'M4 9 V4 H9 M15 4 H20 V9 M20 15 V20 H15 M9 20 H4 V15';
      case 'collapse': return 'M9 4 V9 H4 M20 9 H15 V4 M15 20 V15 H20 M4 15 H9 V20';
      case 'settings': return 'M9 3 H15 L16 6 L19 7 L21 10 L19 12 L21 14 L19 17 L16 18 L15 21 H9 L8 18 L5 17 L3 14 L5 12 L3 10 L5 7 L8 6 Z M12 8 A4 4 0 1 1 12 16 A4 4 0 1 1 12 8';
      case 'server': return 'M3 3 H21 V10 H3 Z M3 14 H21 V21 H3 Z M6 6 H7 M6 17 H7';
      case 'more': return 'M4 11 A1 1 0 1 1 4 13 A1 1 0 1 1 4 11 M12 11 A1 1 0 1 1 12 13 A1 1 0 1 1 12 11 M20 11 A1 1 0 1 1 20 13 A1 1 0 1 1 20 11';
      default: return 'M4 5 L10 11 L4 17 M12 19 H20';
    }
  }

  build() {
    Shape() {
      Path().commands(this.glyphPath())
        .fill(Color.Transparent).stroke(this.color).strokeWidth('1.7px')
        .strokeLineCap(LineCapStyle.Round).strokeLineJoin(LineJoinStyle.Round)
    }
    // SVG path coordinates are px; an explicit px viewport keeps icons sized in vp on dense screens.
    .viewPort({ x: 0, y: 0, width: '24px', height: '24px' })
    .width(this.iconSize).height(this.iconSize).accessibilityLevel('no')
  }
}
