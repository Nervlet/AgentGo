import { TaskCardContent } from '../features/task-status/components/TaskCardContent';
import { TaskSurfaceFormData } from '../core/application/TaskSurfaceModels';

@Entry(new LocalStorage())
@Component
struct TaskStatusCard {
  @LocalStorageProp('card') private card: TaskSurfaceFormData = { items: [], primary: { taskId: '', title: '', project: '', location: '', scope: '', state: 'idle', label: '', detail: '', updatedAt: 0, hasReply: false }, mode: 'recent', countLabel: '', updatedLabel: '', totalCount: 0, refreshLabel: '', moreCount: 0, dimension: 2, formId: '' };
  private open(taskId: string): void {
    const params: Record<string, Object> = {};
    if (taskId) params['taskSurfaceTaskId'] = taskId;
    else params['taskSurfaceList'] = this.card.mode;
    postCardAction(this, { action: 'router', abilityName: 'EntryAbility', params });
  }
  private refresh(): void {
    postCardAction(this, { action: 'call', abilityName: 'EntryAbility',
      params: { method: 'refreshTaskCard', formId: this.card.formId } });
  }
  build() {
    Column() {
      TaskCardContent({ data: this.card, onOpenTask: (taskId: string): void => this.open(taskId),
        onRefresh: (): void => this.refresh() })
    }.width('100%').height('100%')
  }
}
