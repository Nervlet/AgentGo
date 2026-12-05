import { TerminalPreferences, defaultTerminalPreferences } from '../../../core/settings/TerminalPreferences';

export type TerminalInputHandler = (data: string) => void;
export type TerminalResizeHandler = (columns: number, rows: number) => void;

/** The bundled terminal can send input, viewport updates and explicit clipboard or link actions. */
export class TerminalBridge {
  private inputHandler: TerminalInputHandler = (_data: string): void => {};
  private resizeHandler: TerminalResizeHandler = (_columns: number, _rows: number): void => {};
  private readyHandler: () => void = (): void => {};
  private viewportHandler: (value: string) => void = (_value: string): void => {};
  private linkHandler: (value: string) => void = (_value: string): void => {};
  private copyLinkHandler: (value: string) => void = (_value: string): void => {};
  private selectionHandler: (selected: boolean, generation: number) => void = () => {};
  private copySelectionHandler: (text: string, generation: number) => void = () => {};

  private appearance: TerminalPreferences = defaultTerminalPreferences();
  private appearanceHandler: (value: string) => void = (_value: string): void => {};
  private renderedHandler: (generation: number) => void = (_generation: number): void => {};
  private controlHandler: (active: boolean) => void = (_active: boolean): void => {};
  private altHandler: (active: boolean) => void = (_active: boolean): void => {};

  setControlHandler(handler: (active: boolean) => void): void { this.controlHandler = handler; }
  controlModifierChanged(active: boolean): void { this.controlHandler(active); }
  setAltHandler(handler: (active: boolean) => void): void { this.altHandler = handler; }
  altModifierChanged(active: boolean): void { this.altHandler(active); }

  setTerminalAppearance(value: TerminalPreferences): void { this.appearance = { fontId: value.fontId, fontSize: value.fontSize }; }
  getTerminalAppearance(): string { return JSON.stringify(this.appearance); }
  setAppearanceHandler(handler: (value: string) => void): void { this.appearanceHandler = handler; }
  terminalAppearanceChanged(value: string): void { this.appearanceHandler(value); }

  setRenderedHandler(handler: (generation: number) => void): void { this.renderedHandler = handler; }
  terminalRendered(generation: number): void { this.renderedHandler(generation); }

  setInputHandler(handler: TerminalInputHandler): void { this.inputHandler = handler; }
  setResizeHandler(handler: TerminalResizeHandler): void { this.resizeHandler = handler; }
  setReadyHandler(handler: () => void): void { this.readyHandler = handler; }
  setViewportHandler(handler: (value: string) => void): void { this.viewportHandler = handler; }
  setLinkHandler(handler: (value: string) => void): void { this.linkHandler = handler; }
  setCopyLinkHandler(handler: (value: string) => void): void { this.copyLinkHandler = handler; }

  setSelectionHandler(handler: (selected: boolean, generation: number) => void): void { this.selectionHandler = handler; }
  setCopySelectionHandler(handler: (text: string, generation: number) => void): void { this.copySelectionHandler = handler; }
  terminalSelectionChanged(selected: boolean, generation: number): void { this.selectionHandler(selected, generation); }
  copyTerminalSelection(text: string, generation: number): void { this.copySelectionHandler(text, generation); }

  sendInput(data: string): void { this.inputHandler(data); }
  resize(columns: number, rows: number): void { this.resizeHandler(columns, rows); }
  terminalReady(): void { this.readyHandler(); }
  viewportChanged(value: string): void { this.viewportHandler(value); }
  openLink(value: string): void { this.linkHandler(value); }
  copyLink(value: string): void { this.copyLinkHandler(value); }
}
