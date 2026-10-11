import {completionReceipt} from './worktree-service.mjs';

export const worktreeInstructions=`This session owns an isolated Git worktree. The application integrates completed coding tasks into the selected target branch. Work only in the selected worktree; do not modify the original checkout, switch branches, push, reset, or integrate into the target yourself. Follow repository instructions, inspect the final diff, exclude temporary outputs and secrets, and perform checks appropriate to the change. After a coding task is complete, call agentgo_finish_task as your final tool call with status complete and a meaningful, reproducible verificationCommand that succeeds without modifying tracked files. The application runs that command again after incorporating the latest target branch, before integration. A normal answer or the end of a model turn does not authorize integration. For unfinished work or a decision requiring the user, call the tool with status needs_input. Ordinary questions with no code changes need no completion call. Report verification accurately and respond in the user's requested language.`;

export function completionTool(accept){
  return {name:'agentgo_finish_task',label:'完成任务',
    description:'Declare the isolated coding task complete for application-managed verification and integration, or report a required user decision. This tool does not merge or push. Call it last, after all edits and checks.',
    parameters:{type:'object',additionalProperties:false,required:['status','summary','verificationCommand'],properties:{
      status:{type:'string',enum:['complete','needs_input'],description:'Use complete only when the requested coding task is finished; use needs_input for incomplete or ambiguous work.'},
      summary:{type:'string',maxLength:2000,description:'A concise description of the completed change, or the decision the user must make. Use the user\'s requested language.'},
      verificationCommand:{type:'string',maxLength:4000,description:'A reproducible shell command to validate the final integrated tree from the session working directory, following repository instructions. Must leave no uncommitted files. Use an empty string only for needs_input.'}
    }},
    async execute(_id,args){const receipt=completionReceipt(args);accept(receipt);return {content:[{type:'text',text:receipt.status==='complete'?'Completion recorded. The application will verify and integrate according to the session setting. Do not claim integration succeeded yet.':'Decision recorded. Changes remain isolated.'}],details:{status:receipt.status}};}
  };
}
