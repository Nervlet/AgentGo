import { AppKeyboardFocus, KeyboardScope, ShortcutKeyLatch, acceptSuggestionShortcut, submitShortcut } from '../../../shared/model/AppKeyboard';
import { localized } from '../../../shared/i18n/Localization';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { AppAppearance, defaultAppAppearance } from '../../../core/settings/AppAppearance';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';

const EDITOR_PADDING_X = 10;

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
  @Prop editorId: string = 'session-draft-input';
  @Prop accessibilityLabel: string = '';
  @Prop keyboardScope: KeyboardScope = 'composer';
  @Prop maxLength: number = -1;
  @Prop readOnly: boolean = false;
  @Prop suggestion: string = '';
  onAcceptSuggestion: (taskId: string, text: string) => void = (): void => {};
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
  @State private composing: boolean = false;

  aboutToAppear(): void { this.mounted = true; this.measure(); }
  aboutToDisappear(): void {
    AppKeyboardFocus.release(this.keyboardOwner); this.keyboardKeys.clear();
    this.mounted = false; this.measurement.cancel(); this.setComposing(false); this.onFocusChanged(this.taskId, false);
  }

  private handleKey(event: KeyEvent): boolean {
    if (event.type === KeyType.Up) return this.keyboardKeys.release(event.keyCode);
    if (this.keyboardKeys.has(event.keyCode)) return true;
    if (this.readOnly || this.composing) return false;
    if (this.showSuggestion() && acceptSuggestionShortcut(event)) {
      if (event.type === KeyType.Down && this.keyboardKeys.press(event.keyCode)) this.acceptSuggestion();
      return true;
    }
    if (!submitShortcut(event)) return false;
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
      if (!this.value && !this.composing) {
        if (this.inputHeight !== 36) this.inputHeight = 36;
        return;
      }
      const rect = this.controller.getTextContentRect();
      if (!rect || !Number.isFinite(rect.height) || rect.height < 0) return;
      const height = Math.min(116, Math.max(36, Math.ceil(context.px2vp(rect.height)) + 12));
      if (height !== this.inputHeight) this.inputHeight = height;
    });
  }

  private showSuggestion(): boolean { return !this.value && !this.readOnly && !this.composing && !!this.suggestion; }

  private nativePlaceholder(): string { return this.showSuggestion() ? '' : this.placeholder; }

  private focusEditor(): void {
    try { this.getUIContext().getFocusController().requestFocus(this.editorId); } catch (_) {}
  }

  private acceptSuggestion(focus: boolean = false): void {
    if (!this.showSuggestion()) return;
    this.onAcceptSuggestion(this.taskId, this.suggestion);
    if (focus) this.focusEditor();
  }

  @Builder private editor() {
    TextArea({ text: this.value, placeholder: this.nativePlaceholder(), controller: this.controller })
      // Keep the same native editor mounted and the caret at its usual inset while the draft is empty.
      .width(this.showSuggestion() ? EDITOR_PADDING_X + ComponentMetrics.spaceSm : '100%')
      .layoutWeight(this.showSuggestion() ? 0 : 1)
      .height(this.inputHeight)
      .padding({ left: EDITOR_PADDING_X, right: this.showSuggestion() ? 0 : EDITOR_PADDING_X, top: 6, bottom: 6 })
      .fontSize(ComponentMetrics.typeBody)
      .lineHeight(20)
      .fontColor($r('app.color.text_primary'))
      .placeholderColor($r('app.color.workbench_muted'))
      .backgroundColor(Color.Transparent)
      .borderRadius(12)
      .align(Alignment.TopStart)
      .enterKeyType(EnterKeyType.NEW_LINE).maxLength(this.maxLength)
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
      .onFocus(() => { AppKeyboardFocus.claim(this.keyboardOwner, this.keyboardScope); this.onFocusChanged(this.taskId, true); })
      .onBlur(() => { AppKeyboardFocus.release(this.keyboardOwner); this.keyboardKeys.clear(); this.onFocusChanged(this.taskId, false); })
      .onKeyPreIme((event: KeyEvent): boolean => this.handleKey(event))
      .id(this.editorId).accessibilityText(this.accessibilityLabel || this.localized($r('app.string.chat_agent_task_input')))
  }

  build() {
    Row() {
      this.editor()
      if (this.showSuggestion()) {
        FormAction({ actionId: 'composer-prompt-suggestion', label: this.localized($r('app.string.chat_suggestion_tab_key')),
          keycap: true, accessibilityLabel: this.localized($r('app.string.chat_use_prompt_suggestion'), this.suggestion),
          onAction: () => this.acceptSuggestion(true) }).flexShrink(0)
        Text(this.suggestion).id('composer-prompt-preview').layoutWeight(1)
          .constraintSize({ minHeight: ComponentMetrics.touchSize }).align(Alignment.Start)
          .padding({ left: ComponentMetrics.spaceXs, right: EDITOR_PADDING_X })
          .fontSize(ComponentMetrics.typeBody).lineHeight(20).fontColor($r('app.color.workbench_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).focusable(false).accessibilityLevel('no')
          .onClick(() => this.focusEditor())
      }
    }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).alignItems(VerticalAlign.Center)
  }
}
