import { EditorStatus } from '../../../shared/model/EditorStatus';
import { isFeaturePage } from './SettingsNavigation';

/** Explicit editor requests shared by settings navigation and its detail components. */
@Observed
export class SettingsEditorState {
  credentialsEditorState: EditorStatus = { dirty: false, busy: false };
  credentialsLeaveRequest: number = 0;
  credentialsBack: number = 0;
  credentialSelectionMode: boolean = false;
  credentialSelectionKind: string = '';
  credentialDeviceOnlySelection: boolean = false;
  accountsEditorState: EditorStatus = { dirty: false, busy: false };
  accountsLeaveRequest: number = 0;
  accountsBack: number = 0;
  instructionsEditorState: EditorStatus = { dirty: false, busy: false };
  instructionsLeaveRequest: number = 0;
  instructionsBack: number = 0;
  mcpEditorState: EditorStatus = { dirty: false, busy: false };
  mcpLeaveRequest: number = 0;
  featureEditorState: EditorStatus = { dirty: false, busy: false };
  featureLeaveRequest: number = 0;
  networkEditorState: EditorStatus = { dirty: false, busy: false };
  networkLeaveRequest: number = 0;
  networkBack: number = 0;

  /** Asks the page's editor whether it may be left; false when the page has no editor guard. */
  requestLeave(page: string): boolean {
    if (page === 'credentials') this.credentialsLeaveRequest += 1;
    else if (page === 'accounts') this.accountsLeaveRequest += 1;
    else if (page === 'mcp') this.mcpLeaveRequest += 1;
    else if (page === 'agents') this.instructionsLeaveRequest += 1;
    else if (isFeaturePage(page)) this.featureLeaveRequest += 1;
    else if (page === 'network') this.networkLeaveRequest += 1;
    else return false;
    return true;
  }
  /** Pages with in-page navigation handle system back themselves; false when the page has none. */
  requestBack(page: string): boolean {
    if (page === 'credentials') this.credentialsBack += 1;
    else if (page === 'accounts') this.accountsBack += 1;
    else if (page === 'agents') this.instructionsBack += 1;
    else if (page === 'network') this.networkBack += 1;
    else return false;
    return true;
  }
  /** Editors that already approved departure through their own back flow. */
  ownsBack(page: string): boolean { return page === 'credentials' || page === 'accounts' || page === 'agents' || page === 'network'; }
}
