import { common } from '@kit.AbilityKit';
import { AppAppearance, copyAppAppearance, defaultAppAppearance, validAppAppearance } from './AppAppearance';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';

export class AppAppearanceStore {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/app-appearance-v1.json'; }
  load(): AppAppearance {
    const text = readSettingsFile(this.path, 4096);
    if (text === undefined) return defaultAppAppearance();
    const value = JSON.parse(text) as AppAppearance;
    if (!validAppAppearance(value)) throw new Error('App 外观配置无效，原文件已保留');
    return copyAppAppearance(value);
  }
  save(value: AppAppearance): void {
    if (!validAppAppearance(value)) throw new Error('请选择支持的外观与 12–20 号界面字号');
    writeSettingsFile(this.path, JSON.stringify(copyAppAppearance(value)));
  }
}
