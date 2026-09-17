import { ApplicationService } from '../../../core/application/ApplicationService';
import { AppToolArgs } from '../../../core/agent/local/LocalAgentProtocol';

/** Pi adapter. Application operations have no dependency on a mounted page. */
export class AppToolService {
  private application: ApplicationService;
  constructor(application: ApplicationService) { this.application = application; }
  execute(name: string, args: AppToolArgs, sourceId: string): Promise<string> {
    return this.application.execute(name, args, sourceId);
  }
}
