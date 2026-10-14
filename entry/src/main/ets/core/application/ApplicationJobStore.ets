import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { ApplicationJob, ApplicationJobStore } from './ApplicationJobModels';
/** Small durable receipts. Command output remains on the remote host and is fetched in pages. */
export class DeviceApplicationJobStore implements ApplicationJobStore {
  private directory: string;
  constructor(context: common.UIAbilityContext) {
    this.directory=context.filesDir+'/agent-jobs';
  }
  load(): ApplicationJob[] {
    const result: ApplicationJob[]=[];
    if(!fileIo.accessSync(this.directory))return result;
    fileIo.listFileSync(this.directory).filter((name: string): boolean => /^job-[A-Za-z0-9_-]+\.json$/.test(name)).forEach((name: string): void => {
      try {
      const path=this.directory+'/'+name;
      if(fileIo.statSync(path).size>512*1024)throw new Error(localized($r('app.string.application_job_record_is_too_large_the_original_file_was_preserved')));
      const job=JSON.parse(fileIo.readTextSync(path)) as ApplicationJob;
      if(!job||name!==job.id+'.json'||!['command','delegate'].includes(job.kind)||typeof job.sourceId!=='string'||
        typeof job.operationId!=='string'||typeof job.hostId!=='string'||typeof job.targetKey!=='string'||typeof job.sent!=='boolean'||
        typeof job.cancelRequested!=='boolean'||typeof job.createdAt!=='string'||typeof job.updatedAt!=='string'||typeof job.error!=='string'||
        !['queued','preparing','running','cancel_requested','completed','failed','cancelled','interrupted','unknown'].includes(job.status)||
        (job.args!==undefined&&(!job.args||typeof job.args!=='object'||(job.kind==='delegate'&&typeof job.args.prompt!=='string')||(job.kind==='command'&&typeof job.args.command!=='string'))))throw new Error(localized($r('app.string.application_could_not_read_job_record_the_original_file_was_preserved')));
      result.push(job);
      } catch (_) { /* Keep corrupt receipts untouched; one bad job must not prevent opening the App. */ }
    });
    return result;
  }
  save(job: ApplicationJob): void {
    if(!fileIo.accessSync(this.directory))fileIo.mkdirSync(this.directory);
    if(!/^job-[A-Za-z0-9_-]+$/.test(job.id))throw new Error(localized($r('app.string.application_invalid_job_id')));
    const path=this.directory+'/'+job.id+'.json';
    const bytes=new util.TextEncoder().encodeInto(JSON.stringify(job));
    const file=fileIo.openSync(path+'.tmp',fileIo.OpenMode.CREATE|fileIo.OpenMode.READ_WRITE|fileIo.OpenMode.TRUNC);
    try { let offset=0; while(offset<bytes.length){const written=fileIo.writeSync(file.fd,bytes.slice(offset).buffer);if(written<=0)throw new Error(localized($r('app.string.application_job_was_not_saved')));offset+=written;}fileIo.fsyncSync(file.fd); }
    finally {fileIo.closeSync(file);}
    fileIo.renameSync(path+'.tmp',path);
  }
}
