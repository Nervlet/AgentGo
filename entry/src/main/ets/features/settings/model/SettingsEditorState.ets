import { EditorStatus } from '../../../shared/model/EditorStatus';

/** Explicit editor requests shared by settings navigation and its detail components. */
@Observed
export class SettingsEditorState {
  credentialsEditorState: EditorStatus = { dirty: false, busy: false };
  credentialsLeaveRequest: number = 0;
  credentialsBack: number = 0;
  credentialSelectionMode: boolean = false;
  credentialSelectionKind: string = '';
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
}
