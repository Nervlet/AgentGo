import { localized } from '../../shared/i18n/Localization';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BackgroundAllowance, BackgroundDriver } from './BackgroundExecution';
export class DeviceBackgroundDriver implements BackgroundDriver {
  request(expire: () => void): BackgroundAllowance {
    const info=backgroundTaskManager.requestSuspendDelay(localized($r('app.string.application_finish_the_agent_reply_and_save_task_progress')),()=>{hilog.info(0x0000,'AgentGoBackground','Background quota expiring; saving checkpoint');expire();});
    hilog.info(0x0000,'AgentGoBackground','Background quota granted: %{public}d ms',info.actualDelayTime);
    return {id:info.requestId,duration:info.actualDelayTime};
  }
  cancel(id: number): void {backgroundTaskManager.cancelSuspendDelay(id);}
}
