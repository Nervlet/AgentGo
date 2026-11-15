import { AppKeyboardFocus, ShortcutKeyLatch, submitShortcut } from '../../../shared/model/AppKeyboard';
import { localized } from '../../../shared/i18n/Localization';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { AppAppearance, defaultAppAppearance } from '../../../core/settings/AppAppearance';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';

/** Own the editor's geometry so typing/IME layout does not invalidate the conversation tree. */
@Component
export struct ComposerTextArea {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @StorageProp('appAppearance') private appearance: AppAppearance = defaultAppAppearance();
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop taskId: string = '';
  @Prop @Watch('onValueChanged') value: string = '';
  @Prop placeholder: string = '';
  @Prop readOnly: boolean = false;
  onSubmit: (taskId: string) => void = (): void => {};
  private keyboardOwner: number = AppKeyboardFocus.nextOwner();
  private keyboardKeys: ShortcutKeyLatch = new ShortcutKeyLatch();
  onDraft: (taskId: string, value: string) => void = () => {};
  onFocusChanged: (taskId: string, focused: boolean) => void = () => {};
  onComposing: (taskId: string, composing: boolean) => void = () => {};
  @State private inputHeight: number = 36;
  private controller: TextAreaController = new TextAreaController();
  private measurement: FrameUpdate = new FrameUpdate(true);
  private mounted: boolean = false;
  private composing: boolean = false;

  aboutToAppear(): void { this.mounted = true; this.measure(); }
  aboutToDisappear(): void {
    AppKeyboardFocus.release(this.keyboardOwner); this.keyboardKeys.clear();
    this.mounted = false; this.measurement.cancel(); this.setComposing(false); this.onFocusChanged(this.taskId, false);
  }

  private handleKey(event: KeyEvent): boolean {
    if (event.type === KeyType.Up) return this.keyboardKeys.release(event.keyCode);
    if (this.keyboardKeys.has(event.keyCode)) return true;
    if (this.readOnly || this.composing || !submitShortcut(event)) return false;
    if (event.type === KeyType.Down && this.keyboardKeys.press(event.keyCode)) this.onSubmit(this.taskId);
    return true;
  }

  private setComposing(composing: boolean): void {
    if (this.composing === composing) return;
    this.composing = composing; this.onComposing(this.taskId, composing);
  }

  private onValueChanged(): void {
    // Clear/send/voice insertion also update geometry, even without a native onChange event.
    if (!this.value && !this.composing) this.inputHeight = 36;
    this.measure();
  }

  private changed(value: string, preview?: PreviewText): void {
    if (this.readOnly) return;
    this.setComposing((preview?.value.length ?? 0) > 0);
    this.onDraft(this.taskId, value);
    this.measure();
  }

  private measure(): void {
    if (!this.mounted) return;
    const context = this.getUIContext();
    // Read after native text layout, including soft wraps and IME preview text. Never count '\n'.
    this.measurement.request(context, (): void => {
      if (!this.mounted) return;
      const rect = this.controller.getTextContentRect();
      if (!rect || !Number.isFinite(rect.height) || rect.height < 0) return;
      const height = Math.min(116, Math.max(36, Math.ceil(context.px2vp(rect.height)) + 12));
      if (height !== this.inputHeight) this.inputHeight = height;
    });
  }

  build() {
    TextArea({ text: this.value, placeholder: this.placeholder, controller: this.controller })
      .width('100%')
      .height(this.inputHeight)
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .fontSize(ComponentMetrics.typeBody)
      .lineHeight(20)
      .fontColor($r('app.color.text_primary'))
      .placeholderColor($r('app.color.text_muted'))
      .backgroundColor(Color.Transparent)
      .borderRadius(12)
      .align(Alignment.TopStart)
      .enterKeyType(EnterKeyType.NEW_LINE)
      .keyboardAppearance(this.appearance.theme === 'dark' ? KeyboardAppearance.DARK_IMMERSIVE :
        this.appearance.theme === 'light' ? KeyboardAppearance.LIGHT_IMMERSIVE : KeyboardAppearance.NONE_IMMERSIVE)
      .enableKeyboardOnFocus(!this.readOnly)
      .focusable(!this.readOnly)
      .onWillInsert((): boolean => !this.readOnly)
      .onWillDelete((): boolean => !this.readOnly)
      // A height limit keeps all text editable/scrollable; maxLines would clip long drafts.
      .onChange((value: string, preview?: PreviewText): void => this.changed(value, preview))
      .onSizeChange((oldSize: SizeOptions, newSize: SizeOptions): void => {
        if (oldSize.width !== newSize.width) this.measure();
      })
      .onEditChange((): void => this.measure())
      .onFocus(() => { AppKeyboardFocus.claim(this.keyboardOwner, 'composer'); this.onFocusChanged(this.taskId, true); })
      .onBlur(() => { AppKeyboardFocus.release(this.keyboardOwner); this.keyboardKeys.clear(); this.onFocusChanged(this.taskId, false); })
      .onKeyPreIme((event: KeyEvent): boolean => this.handleKey(event))
      .id('session-draft-input').accessibilityText(this.localized($r('app.string.chat_agent_task_input')))
  }
}
