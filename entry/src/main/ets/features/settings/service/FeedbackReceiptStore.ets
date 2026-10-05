import { common } from '@kit.AbilityKit';
import { readSettingsFile, writeSettingsFile } from '../../../core/storage/SettingsFile';

interface FeedbackReceipt { key: string; sentAt: number; }

/** Local receipt IDs only; never retain error bodies, diagnostics or credentials here. */
export class FeedbackReceiptStore {
  private path: string;
  private receipts: FeedbackReceipt[] = [];
  private readable: boolean = true;
  constructor(context: common.UIAbilityContext) {
    this.path = context.filesDir + '/feedback-receipts.json';
    try {
      const text = readSettingsFile(this.path, 131072);
      if (text === undefined) return;
      const values = JSON.parse(text) as FeedbackReceipt[];
      if (!Array.isArray(values) || values.length > 200 || !values.every((value: FeedbackReceipt): boolean =>
        !!value && typeof value.key === 'string' && value.key.length > 0 && value.key.length <= 512 &&
        !/[\u0000-\u001f]/.test(value.key) && Number.isSafeInteger(value.sentAt) && value.sentAt > 0)) throw new Error('invalid receipts');
      this.receipts = values;
    } catch (_) { this.readable = false; }
  }
  keys(): string[] { return this.receipts.map((value: FeedbackReceipt): string => value.key); }
  has(key: string): boolean { return this.receipts.some((value: FeedbackReceipt): boolean => value.key === key); }
  remember(key: string): boolean {
    if (!key || key.length > 512 || /[\u0000-\u001f]/.test(key)) return false;
    this.receipts = this.receipts.filter((value: FeedbackReceipt): boolean => value.key !== key);
    this.receipts.push({ key, sentAt: Date.now() });
    this.receipts = this.receipts.slice(-200);
    if (!this.readable) return false;
    try { writeSettingsFile(this.path, JSON.stringify(this.receipts)); return true; }
    catch (_) { return false; }
  }
}
