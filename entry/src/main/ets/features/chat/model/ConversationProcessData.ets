import { ChatContentBlockState } from './MarkdownPresentation';

export function processViewportHeight(count: number): number {
  const rows = Math.max(0, Math.min(3, Math.floor(count)));
  return rows * 44 + Math.max(0, rows - 1) * 8;
}

/** Virtualize the live process independently from the surrounding conversation. */
export class ConversationProcessData implements IDataSource {
  private items: ChatContentBlockState[] = [];
  private listeners: DataChangeListener[] = [];
  totalCount(): number { return this.items.length; }
  getData(index: number): ChatContentBlockState { return this.items[index]; }
  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) this.listeners.push(listener);
  }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((value: DataChangeListener): boolean => value !== listener);
  }
  update(items: ChatContentBlockState[]): void {
    let prefix = 0;
    while (prefix < this.items.length && prefix < items.length && this.items[prefix] === items[prefix]) prefix++;
    let suffix = 0;
    while (suffix < this.items.length - prefix && suffix < items.length - prefix &&
      this.items[this.items.length - 1 - suffix] === items[items.length - 1 - suffix]) suffix++;
    const removed = this.items.length - prefix - suffix;
    const added = items.length - prefix - suffix;
    if (removed > 0) {
      this.items.splice(prefix, removed);
      this.listeners.forEach((listener: DataChangeListener) => listener.onDatasetChange([
        { type: DataOperationType.DELETE, index: prefix, count: removed }
      ]));
    }
    if (added > 0) {
      this.items.splice(prefix, 0, ...items.slice(prefix, prefix + added));
      this.listeners.forEach((listener: DataChangeListener) => listener.onDatasetChange([
        { type: DataOperationType.ADD, index: prefix, count: added }
      ]));
    }
  }
}
