import { common } from '@kit.AbilityKit';

export interface TaskPetWindow {
  start(context: common.UIAbilityContext, onState: (active: boolean, visible: boolean) => void): Promise<void>;
  stop(): Promise<void>;
  restore(taskId: string): Promise<void>;
  dispose(): void;
}
