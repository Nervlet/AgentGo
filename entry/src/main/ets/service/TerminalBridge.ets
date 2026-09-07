export type TerminalInputHandler = (data: string) => void;
export type TerminalResizeHandler = (columns: number, rows: number) => void;

export class TerminalBridge {
  private inputHandler: TerminalInputHandler = (_data: string): void => {};
  private resizeHandler: TerminalResizeHandler = (_columns: number, _rows: number): void => {};
  private readyHandler: () => void = (): void => {};

  setInputHandler(handler: TerminalInputHandler): void {
    this.inputHandler = handler;
  }

  setResizeHandler(handler: TerminalResizeHandler): void {
    this.resizeHandler = handler;
  }

  setReadyHandler(handler: () => void): void {
    this.readyHandler = handler;
  }

  sendInput(data: string): void {
    this.inputHandler(data);
  }

  resize(columns: number, rows: number): void {
    this.resizeHandler(columns, rows);
  }

  terminalReady(): void {
    this.readyHandler();
  }
}

