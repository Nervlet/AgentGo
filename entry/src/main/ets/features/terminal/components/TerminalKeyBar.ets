import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

interface TerminalKeyPair {
  top: string;
  bottom: string;
}

interface TerminalKeyGroupWidths {
  left: number;
  right: number;
}

type TerminalKeySide = 'left' | 'right';

/** Separate corner groups leave the terminal center clear and keep native touch targets intact. */
@Component
export struct TerminalKeyBar {
  @Prop inputEnabled: boolean = false;
  @Prop controlActive: boolean = false;
  @Prop altActive: boolean = false;
  onKey: (key: string) => void = (_key: string): void => {};
  onClearModifiers: () => void = (): void => {};
  onHide: () => void = (): void => {};
  @State private functionKeys: boolean = false;
  @State private paneWidth: number = 320;

  private leftPairs(): TerminalKeyPair[] {
    const modifiers: TerminalKeyPair[] = [
      { top: 'Esc', bottom: 'Tab' }, { top: 'Fn', bottom: 'Ctrl' }, { top: 'Alt', bottom: '' }
    ];
    const extra: TerminalKeyPair[] = this.functionKeys ? [
      { top: 'F1', bottom: 'F7' }, { top: 'F2', bottom: 'F8' },
      { top: 'F3', bottom: 'F9' }, { top: 'F4', bottom: 'F10' },
      { top: 'F5', bottom: 'F11' }, { top: 'F6', bottom: 'F12' }
    ] : [
      { top: '/', bottom: '-' }, { top: '|', bottom: '~' },
      { top: '_', bottom: '\\' }, { top: '[', bottom: ']' }
    ];
    return modifiers.concat(extra);
  }

  private rightPairs(): TerminalKeyPair[] {
    return [
      { top: '', bottom: '←' }, { top: '↑', bottom: '↓' }, { top: '', bottom: '→' },
      { top: 'Home', bottom: 'End' }, { top: 'PgUp', bottom: 'PgDn' }
    ];
  }

  private keyWidth(key: string): number {
    const minimum = ['Home', 'End', 'PgUp', 'PgDn'].includes(key) ?
      ComponentMetrics.touchSize + ComponentMetrics.spaceLg : ComponentMetrics.touchSize;
    try {
      const ui = this.getUIContext();
      const width = ui.px2vp(Number(ui.getMeasureUtils().measureTextSize({
        textContent: key, fontSize: ComponentMetrics.typeCaption + 'fp'
      }).width));
      if (Number.isFinite(width) && width > 0) {
        // Use the same fp metrics as Text, including system font scaling, plus padding and breathing room.
        return Math.max(minimum, Math.ceil(width) + ComponentMetrics.spaceSm * 2);
      }
    } catch (_) {}
    return minimum;
  }

  private columnWidth(pair: TerminalKeyPair): number {
    return Math.max(this.keyWidth(pair.top), this.keyWidth(pair.bottom));
  }

  private pairsWidth(pairs: TerminalKeyPair[]): number {
    return pairs.reduce((width: number, pair: TerminalKeyPair): number => width + this.columnWidth(pair), 0) +
      Math.max(0, pairs.length - 1) * ComponentMetrics.spaceXs;
  }

  private groupWidths(): TerminalKeyGroupWidths {
    const available = Math.max(0, this.paneWidth - ComponentMetrics.spaceXs * 2 - ComponentMetrics.spaceSm);
    const leftPairs = this.leftPairs(), rightPairs = this.rightPairs();
    const actionWidth = ComponentMetrics.spaceXs + ComponentMetrics.touchSize;
    const rightMaximum = this.pairsWidth(rightPairs) + actionWidth;
    const rightArrows = this.pairsWidth(rightPairs.slice(0, 3)) + actionWidth;
    const leftKey = leftPairs.reduce((width: number, pair: TerminalKeyPair): number =>
      Math.max(width, this.columnWidth(pair)), ComponentMetrics.touchSize);
    const rightKey = rightPairs.reduce((width: number, pair: TerminalKeyPair): number =>
      Math.max(width, this.columnWidth(pair)), ComponentMetrics.touchSize);
    const leftMinimum = Math.min(this.pairsWidth(leftPairs.slice(0, 2)), Math.max(leftKey, available - rightArrows));
    // Prioritize the complete arrow cluster when space allows, without making either scroll viewport narrower than a key.
    const left = Math.min(this.pairsWidth(leftPairs.slice(0, 3)), Math.max(0, available - rightKey - actionWidth),
      Math.max(leftMinimum, available - rightMaximum));
    return { left, right: Math.max(0, Math.min(rightMaximum, available - left)) };
  }

  private helperResponseRegions(): Rectangle[] {
    const widths = this.groupWidths();
    // The empty middle belongs to the Web terminal, not to a full-width invisible touch blocker.
    return [
      { x: 0, y: 0, width: widths.left + ComponentMetrics.spaceXs, height: '100%' },
      { x: Math.max(0, this.paneWidth - widths.right - ComponentMetrics.spaceXs), y: 0,
        width: widths.right + ComponentMetrics.spaceXs, height: '100%' }
    ];
  }

  private updatePaneWidth(width: number): void {
    if (Number.isFinite(width) && width > 0 && width !== this.paneWidth) this.paneWidth = width;
  }

  private selected(key: string): boolean {
    return key === 'Ctrl' ? this.controlActive : key === 'Alt' ? this.altActive : key === 'Fn' && this.functionKeys;
  }

  private keyName(key: string): string {
    if (key === 'Ctrl' || key === 'Alt') return (key === 'Ctrl' ? 'Control' : 'Alt') + ' 组合键，' +
      (this.selected(key) ? '已开启，作用于下一次输入' : '未开启');
    if (key === 'Fn') return this.functionKeys ? '收起 F1 到 F12 功能键' : '显示 F1 到 F12 功能键';
    if (key === 'Esc') return 'Escape 键';
    if (key === 'Tab') return 'Tab 补全键';
    if (key === '↑') return '向上方向键';
    if (key === '↓') return '向下方向键';
    if (key === '←') return '向左方向键';
    if (key === '→') return '向右方向键';
    if (key === 'PgUp') return 'Page Up 向上翻页';
    if (key === 'PgDn') return 'Page Down 向下翻页';
    return key + ' 键';
  }

  private press(key: string): void {
    if (!this.inputEnabled || !key) return;
    if (key === 'Fn') {
      this.functionKeys = !this.functionKeys;
      this.onClearModifiers();
    } else this.onKey(key);
  }

  @Builder private keyButton(key: string) {
    Button({ type: ButtonType.Normal }) {
      Text(key).fontSize(ComponentMetrics.typeCaption).maxLines(1).textAlign(TextAlign.Center)
        .fontColor(this.selected(key) ? $r('app.color.terminal_background') : $r('app.color.terminal_foreground'))
    }.id('terminal-key-' + key).width('100%').constraintSize({ minWidth: ComponentMetrics.touchSize })
      .height(ComponentMetrics.touchSize).padding(ComponentMetrics.spaceXs).borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(this.selected(key) ? $r('app.color.terminal_helper_key_selected_background') : $r('app.color.terminal_helper_key_background'))
      .enabled(this.inputEnabled).focusable(false).focusOnTouch(false)
      .accessibilityText(this.keyName(key)).onClick(() => this.press(key))
  }

  @Builder private keyGroup(side: TerminalKeySide) {
    Scroll() {
      Row({ space: ComponentMetrics.spaceXs }) {
        // Read reactive state inside the builder; passing widths/pairs by value freezes them at the initial layout.
        ForEach(side === 'left' ? this.leftPairs() : this.rightPairs(), (pair: TerminalKeyPair) => {
          Column({ space: ComponentMetrics.spaceXs }) {
            if (pair.top.length > 0) this.keyButton(pair.top)
            else {
              Blank().width('100%').height(ComponentMetrics.touchSize).hitTestBehavior(HitTestMode.None)
                .accessibilityLevel('no')
            }
            if (pair.bottom.length > 0) this.keyButton(pair.bottom)
            else {
              Blank().width('100%').height(ComponentMetrics.touchSize).hitTestBehavior(HitTestMode.None)
                .accessibilityLevel('no')
            }
          }.width(this.columnWidth(pair))
        }, (pair: TerminalKeyPair) => pair.bottom || pair.top)
      }
    }.id('terminal-helper-' + side).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      .width(side === 'left' ? this.groupWidths().left :
        Math.max(0, this.groupWidths().right - ComponentMetrics.touchSize - ComponentMetrics.spaceXs))
      .height(ComponentMetrics.touchSize * 2 + ComponentMetrics.spaceXs)
  }

  build() {
    Row() {
      this.keyGroup('left')
      Blank().layoutWeight(1).hitTestBehavior(HitTestMode.None)
      Row({ space: ComponentMetrics.spaceXs }) {
        this.keyGroup('right')
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'chevron-down', iconSize: ComponentMetrics.iconAction,
            color: $r('app.color.terminal_foreground') })
        }.id('terminal-helper-hide').width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize)
          .padding(0).backgroundColor($r('app.color.terminal_helper_key_background')).borderRadius(ComponentMetrics.controlRadius)
          .focusable(false).focusOnTouch(false)
          .accessibilityText('隐藏终端辅助按键').onClick(() => this.onHide())
      }.width(this.groupWidths().right).alignItems(VerticalAlign.Bottom).clip(true)
    }.width('100%').padding(ComponentMetrics.spaceXs).backgroundColor(Color.Transparent)
      .responseRegion(this.helperResponseRegions())
      .onSizeChange((_oldSize: SizeOptions, newSize: SizeOptions) => this.updatePaneWidth(Number(newSize.width)))
      .onTouch((event: TouchEvent) => event.stopPropagation())
  }
}
