export interface BrowserNode {
  ref: string;
  tag: string;
  label: string;
  clickable: boolean;
}

export interface BrowserSnapshot {
  title: string;
  nodes: BrowserNode[];
}

interface ArkWebNode {
  id?: string;
  tag?: string;
  text?: string;
  title?: string;
  visible?: boolean;
  xpath?: string;
  clickable?: boolean;
  children_nodes?: ArkWebNode[];
}

interface ArkWebSnapshot { title?: string; children_nodes?: ArkWebNode[]; }
interface ArkWebClickResult { code?: number; }
interface ArkWebCaptureResult { code?: number; data?: string; }
interface ClickTarget { id: string; xpath: string; tag: string; label: string; }
type NativeBrowserCommand = 'dom' | 'click' | 'capture';

const MAX_DOM_LENGTH: number = 512 * 1024;
const MAX_NODES: number = 100;
const MAX_DEPTH: number = 32;
const MAX_PNG_LENGTH: number = 1024 * 1024;
const SNAPSHOT_COMMAND: string = '{"method":"getFullDom","params":{"wants":["id","xpath","title","visible","clickable"]}}';
const MAIN_DOCUMENT_PATH: RegExp = /^\/html\[1\]\/body\[1\](?:\/[a-z][a-z0-9_-]*\[[1-9][0-9]*\])+$/;

function boundedText(value: string | undefined, maximum: number): string {
  return typeof value === 'string' ? value.replace(/\s+/g, ' ').trim().slice(0, maximum) : '';
}

function labelFor(node: ArkWebNode): string {
  const direct = boundedText(node.text, 240);
  if (direct) return direct;
  let label = '';
  if (Array.isArray(node.children_nodes)) {
    for (const child of node.children_nodes) {
      if (child?.tag === '#text' && child.visible !== false) label = boundedText(label + ' ' + boundedText(child.text, 240), 240);
      if (label.length === 240) break;
    }
  }
  return label || boundedText(node.title, 240);
}

/** Narrow adapter for one dedicated WebView. The view owner supplies lifecycle and authorization. */
export class ArkWebPage {
  private readonly execute: (command: string) => Promise<string>;
  private readonly available: () => boolean;
  private readonly beforeCommand?: () => Promise<void>;
  private readonly commandTimeoutMs: number;
  private readonly nativeCommands: Map<NativeBrowserCommand, Promise<string>> = new Map<NativeBrowserCommand, Promise<string>>();
  private generation: number = 0;
  // Keep refs distinct even when an evicted session mounts a different WebView.
  private static nextSnapshot: number = 100000000000 + (Date.now() % 800000000000);
  private busy: boolean = false;
  private clickable: Map<string, ClickTarget> = new Map<string, ClickTarget>();

  constructor(execute: (command: string) => Promise<string>, available: () => boolean,
    beforeCommand?: () => Promise<void>, commandTimeoutMs: number = 4000) {
    this.execute = execute;
    this.available = available;
    this.beforeCommand = beforeCommand;
    this.commandTimeoutMs = commandTimeoutMs;
  }

  /** Called before navigation and when access to the view ends. Never releases an in-flight operation. */
  invalidate(): void {
    this.generation++;
    this.clickable.clear();
  }

  /** Navigation discards reads of the old document; a dispatched click cannot be canceled. */
  navigationStarted(): void {
    this.invalidate();
    this.nativeCommands.delete('dom'); this.nativeCommands.delete('capture');
  }

  rendererReplaced(): void { this.invalidate(); this.nativeCommands.clear(); }

  private async exclusive<T>(operation: (generation: number) => Promise<T>): Promise<T> {
    if (!this.available()) throw new Error('The browser page is not available.');
    if (this.busy) throw new Error('The browser page is busy.');
    this.busy = true;
    try { return await operation(this.generation); }
    finally { this.busy = false; }
  }

  private assertCurrent(generation: number): void {
    if (generation !== this.generation || !this.available()) throw new Error('The browser page changed.');
  }

  private async command(kind: NativeBrowserCommand, command: string, generation: number): Promise<string> {
    this.assertCurrent(generation);
    if (this.nativeCommands.has(kind)) throw new Error('An earlier ArkWeb command is still pending. Inspect the page before trying again.');
    if (this.beforeCommand) await this.beforeCommand();
    this.assertCurrent(generation);
    const native = this.execute(command);
    this.nativeCommands.set(kind, native);
    const complete = (): void => { if (this.nativeCommands.get(kind) === native) this.nativeCommands.delete(kind); };
    native.then(complete, complete);
    let timer = -1;
    try {
      const timeout = new Promise<string>((_resolve, reject) => {
        timer = setTimeout(() => {
          this.invalidate();
          reject(new Error('ArkWeb did not finish the command. Inspect the current page before repeating any action.'));
        }, this.commandTimeoutMs);
      });
      const response = await Promise.race([native, timeout]);
      this.assertCurrent(generation);
      return response;
    } finally { if (timer !== -1) clearTimeout(timer); }
  }

  async snapshot(): Promise<BrowserSnapshot> {
    return this.exclusive(async (generation: number): Promise<BrowserSnapshot> => {
      this.clickable.clear();
      const snapshot = await this.readDom(generation);
      this.assertCurrent(generation);
      const nodes: BrowserNode[] = [];
      this.project(snapshot.children_nodes ?? [], nodes, `s${++ArkWebPage.nextSnapshot}-`, 0);
      return { title: boundedText(snapshot.title, 240), nodes };
    });
  }

  private async readDom(generation: number): Promise<ArkWebSnapshot> {
    const raw = await this.command('dom', SNAPSHOT_COMMAND, generation);
    if (!raw || raw.length > MAX_DOM_LENGTH) throw new Error('The browser snapshot is unavailable or exceeds the limit.');
    const snapshot = JSON.parse(raw) as ArkWebSnapshot;
    if (!snapshot || !Array.isArray(snapshot.children_nodes)) throw new Error('The browser did not return a page snapshot.');
    return snapshot;
  }

  private project(source: ArkWebNode[], output: BrowserNode[], prefix: string, depth: number): void {
    if (depth >= MAX_DEPTH) return;
    for (const item of source) {
      if (output.length >= MAX_NODES) return;
      if (!item || item.visible !== true || item.tag === '#text') continue;
      const tag = boundedText(item.tag, 40);
      const label = labelFor(item);
      const id = item.id;
      const xpath = item.xpath;
      const target = item.clickable === true && typeof id === 'string' && id.length > 0 && id.length <= 256 &&
        typeof xpath === 'string' && xpath.length <= 512 && MAIN_DOCUMENT_PATH.test(xpath);
      if (tag && (label || target)) {
        const ref = prefix + (output.length + 1);
        if (target && id && xpath) this.clickable.set(ref, { id, xpath, tag, label });
        output.push({ ref, tag, label, clickable: target });
      }
      if (Array.isArray(item.children_nodes)) this.project(item.children_nodes, output, prefix, depth + 1);
    }
  }

  private matchesTarget(source: ArkWebNode[], target: ClickTarget, depth: number): boolean {
    if (depth >= MAX_DEPTH) return false;
    return source.some((item: ArkWebNode): boolean => {
      if (!item || item.visible !== true) return false;
      if (item.xpath === target.xpath) {
        return item.id === target.id && item.clickable === true && item.tag === target.tag && labelFor(item) === target.label;
      }
      return Array.isArray(item.children_nodes) && this.matchesTarget(item.children_nodes, target, depth + 1);
    });
  }

  /** An acknowledgement is not an observed page effect. Never retry a click automatically. */
  async click(ref: string, current: () => boolean = (): boolean => true): Promise<void> {
    await this.exclusive(async (generation: number): Promise<void> => {
      const target = this.clickable.get(ref);
      if (!target) throw new Error('This browser reference has expired or cannot be clicked. Take a new snapshot.');
      this.clickable.clear();
      const snapshot = await this.readDom(generation);
      if (!this.matchesTarget(snapshot.children_nodes ?? [], target, 0)) throw new Error('The browser target changed. Take a new snapshot.');
      if (!current()) throw new Error('The on-device browser session ended.');
      // Some ArkWeb builds implement the OpenHarmony controller's literal "XPath/nodeid" key.
      // Send both exact locators from the verified snapshot in one command, never a second click.
      const params = `"nodeid":${JSON.stringify(target.id)},"XPath/nodeid":${JSON.stringify(target.xpath)}`;
      const raw = await this.command('click', '{"method":"click","params":{' + params + '}}', generation);
      if (!raw) return;
      const code = (JSON.parse(raw) as ArkWebClickResult)?.code;
      if (code !== 10) {
        const suffix = Number.isSafeInteger(code) ? ` (ArkWeb status ${code})` : '';
        throw new Error(`The browser did not accept the click${suffix}.`);
      }
    });
  }

  async screenshot(): Promise<string> {
    return this.exclusive(async (generation: number): Promise<string> => {
      const raw = await this.command('capture', '{"method":"screenCapture"}', generation);
      this.assertCurrent(generation);
      if (raw.length > MAX_PNG_LENGTH + 128) throw new Error('The browser screenshot exceeds the limit.');
      let png = raw;
      if (raw.startsWith('{')) {
        const result = JSON.parse(raw) as ArkWebCaptureResult;
        png = result?.code === 10 && typeof result.data === 'string' ? result.data : '';
      }
      if (png.length > MAX_PNG_LENGTH || png.length % 4 !== 0 || !/^iVBORw0KGgo[A-Za-z0-9+/]*={0,2}$/.test(png)) {
        throw new Error('The browser screenshot is unavailable or exceeds the limit.');
      }
      return png;
    });
  }
}
