/** Native Text selection overlays outlive focus changes. Dismiss them before moving the chat. */
export class ChatTextSelection {
  private static active: TextController | undefined = undefined;

  static changed(controller: TextController, start: number, end: number): void {
    if (start >= 0 && end >= 0 && start !== end) {
      ChatTextSelection.active = controller;
    } else if (ChatTextSelection.active === controller) {
      ChatTextSelection.active = undefined;
    }
  }

  static hasSelection(): boolean { return ChatTextSelection.active !== undefined; }

  static dismiss(): void {
    const controller = ChatTextSelection.active;
    // Clear ownership before invoking native callbacks; repeated dismissals are harmless.
    ChatTextSelection.active = undefined;
    if (!controller) return;
    // API 23 clears the highlight too. Older systems still support closing handles/menu below.
    try { controller.setTextSelection(0, 0, { menuPolicy: MenuPolicy.HIDE }); } catch (_) {}
    try { controller.closeSelectionMenu(); } catch (_) {}
  }

  static release(controller: TextController): void {
    if (ChatTextSelection.active === controller) ChatTextSelection.dismiss();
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
