/** Native Text selection overlays outlive focus changes. Dismiss them before moving the chat. */
export class ChatTextSelection {
  private static active: TextController | undefined = undefined;
  private static activeGroup?: () => void;

  static changed(controller: TextController, start: number, end: number): void {
    if (start >= 0 && end >= 0 && start !== end) {
      ChatTextSelection.active = controller;
    } else if (ChatTextSelection.active === controller) {
      ChatTextSelection.active = undefined;
    }
  }

  static groupChanged(clear: () => void, selected: boolean): void {
    if (selected) ChatTextSelection.activeGroup = clear;
    else if (ChatTextSelection.activeGroup === clear) ChatTextSelection.activeGroup = undefined;
  }

  static releaseGroup(clear: () => void): void {
    if (ChatTextSelection.activeGroup === clear) ChatTextSelection.dismiss();
  }

  static hasSelection(): boolean { return ChatTextSelection.active !== undefined || ChatTextSelection.activeGroup !== undefined; }

  static dismiss(): void {
    const group = ChatTextSelection.activeGroup;
    const controller = ChatTextSelection.active;
    // Clear ownership before invoking native callbacks; repeated dismissals are harmless.
    ChatTextSelection.activeGroup = undefined;
    ChatTextSelection.active = undefined;
    if (group) group();
    else if (controller) ChatTextSelection.clearText(controller);
  }

  private static clearText(controller: TextController): void {
    // API 23 clears the highlight too. Older systems still support closing handles/menu below.
    try { controller.setTextSelection(0, 0, { menuPolicy: MenuPolicy.HIDE }); } catch (_) {}
    try { controller.closeSelectionMenu(); } catch (_) {}
  }

  static release(controller: TextController): void {
    if (ChatTextSelection.active !== controller) return;
    ChatTextSelection.active = undefined;
    // Virtualized rows can be released without ending the whole transcript selection.
    if (!ChatTextSelection.activeGroup) ChatTextSelection.clearText(controller);
  }
}

/** Each Text node needs its own stable controller, including individual Markdown table cells. */
export class ChatTextSelectionOwner {
  private controllers: Map<string, TextController> = new Map<string, TextController>();

  controller(key: string = 'text'): TextController {
    let controller = this.controllers.get(key);
    if (!controller) {
      controller = new TextController();
      this.controllers.set(key, controller);
    }
    return controller;
  }

  changed(key: string, start: number, end: number): void {
    ChatTextSelection.changed(this.controller(key), start, end);
  }

  release(key: string): void {
    const controller = this.controllers.get(key);
    if (controller) ChatTextSelection.release(controller);
    this.controllers.delete(key);
  }

  dispose(): void {
    this.controllers.forEach((controller: TextController) => ChatTextSelection.release(controller));
    this.controllers.clear();
  }
}
