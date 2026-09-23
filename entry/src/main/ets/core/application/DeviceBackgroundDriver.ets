import { hilog } from '@kit.PerformanceAnalysisKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BackgroundAllowance, BackgroundDriver } from './BackgroundExecution';
export class DeviceBackgroundDriver implements BackgroundDriver {
  request(expire: () => void): BackgroundAllowance {
    const info=backgroundTaskManager.requestSuspendDelay('完成 Agent 回答并保存任务进度',()=>{hilog.info(0x0000,'AgentGoBackground','Background quota expiring; saving checkpoint');expire();});
    hilog.info(0x0000,'AgentGoBackground','Background quota granted: %{public}d ms',info.actualDelayTime);
    return {id:info.requestId,duration:info.actualDelayTime};
  }
  cancel(id: number): void {backgroundTaskManager.cancelSuspendDelay(id);}
}
