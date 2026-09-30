# Nervlet Remote protocol v3

Transport: UTF-8 JSONL over an SSH exec channel without a PTY. stdout is protocol only. Every request and response includes v: 3 and a nonempty string id (max 160 characters). Requests use {v,id,method,params}; success responses use {v,id,result}; failures use {v,id,error:{code,message}}. Events use {v:3,event:{sessionId,runId,seq,type,time,data}}. time is ISO-8601; seq is a strictly increasing integer per session. runId may be null for session events.

Credentials occur only in run.start, session.compact, session.title.generate and credentials.check request bodies, never response/events/control state/command line. Secret values are not request-deduplication material. Models: {provider:string,modelId:string,baseUrl?:string,thinkingLevel?:"off"|"minimal"|"low"|"medium"|"high"|"xhigh"|"max",config?:{region?:string,azureDeployment?:string,azureApiVersion?:string,cloudflareAccountId?:string,cloudflareGatewayId?:string}}, restricted to the pinned API-Key providers and OAuth-only `openai-codex` in [src/provider-catalog.mjs](src/provider-catalog.mjs). A nonempty baseUrl must be an absolute HTTPS URL (HTTP allowed only for loopback), without embedded credentials, query or fragment. An empty optional baseUrl preserves the provider's native model endpoint; Azure requires an explicit endpoint. Only the selected provider's public config fields are accepted, and configured defaults are applied. These fields may be persisted with the model selection and must not contain credentials. Changing provider, endpoint or public configuration requires the App to supply the key again. Radius accepts modelId:"auto" to select a model from its bounded authenticated directory at run start.

API key credential: `{apiKey:string,authType?:"apiKey"}`. Codex credential: `{apiKey:string,authType:"oauth",accountId:string,expiresAt:number}`, where apiKey is the access token and expiresAt is Unix time in milliseconds. Before sending OAuth credentials, the App must require the `credentials.oauth.openai-codex` hello capability. Codex accepts only `https://chatgpt.com/backend-api`; refresh tokens and extra credential fields are rejected. The remote checks JWT shape, account association and the earlier of JWT/broker expiry; OpenAI verifies authenticity. The phone handles login/refresh; the remote never refreshes or persists tokens. Steering and follow-up reuse the active run's token, so expiry can require a new run with refreshed phone credentials. See [credentials and resources](README.md#credentials-and-resources) for transport and provider details.

Only protocol v3 and control-state version 3 are supported. Pi's own version-3 session JSONL is the authoritative conversation history. AgentGo does not maintain or migrate a second transcript or event journal. Existing native Pi directories can be attached using `session.resume` with the original session ID and canonical cwd. Old App journals are not read or rewritten; their old request/control metadata is not imported. An older daemon must be stopped independently while idle before switching to the new App/runtime together. There is no fallback protocol or automatic data deletion.

## Methods

- hello({protocolVersion:3}) -> {protocolVersion:3,version:string,pid:number,environment:'stable'|'dev',sdkReady:boolean,capabilities:string[]}. Reject incompatible version with PROTOCOL_MISMATCH. Must be the first request on each connection.
- plugins.list({}) -> {plugins:[{id,name,version,description,enabled:boolean}]}. Only maintained bundled plugins; no install endpoint.
- credentials.check({model,credential}) -> {valid:true,checkedAt:string,modelAvailable:boolean}. Non-generating model-list request; no paid inference. Errors use AUTH_FAILED, MODEL_NOT_FOUND, NETWORK_ERROR, UNSUPPORTED_VALIDATION. An endpoint that does not offer a model list cannot be reported as validated.
- session.resume({sessionId:string,cwd:string,projectId?:string,title?:string}) -> {snapshot}. sessionId is a stable App-assigned identifier matching [A-Za-z0-9_-]{1,100}. cwd must exist and be absolute; ~ and ~/ are expanded to the remote user home. Existing IDs must retain the same canonical cwd; conflict is SESSION_CONFLICT. No model credentials required. Available when hello includes `sessions.resume`. Atomically ensure the session and subscribe this connection. Sends one authoritative snapshot, then only live events with seq > snapshot.latestSeq; no history event replay or second snapshot. There is no await gap between creating/reading the session, subscribing, and sending the snapshot response. Resuming preserves the active run and its output and never starts a model or repeats a tool operation. The obsolete session.ensure RPC has been removed; session.subscribe remains the current event-gap recovery method.
- session.delete({sessionId,cwd,projectId}) -> {sessionId,deleted:true}. Requires `session.delete` capability. Deletes the session control state and its isolated Pi directory; project files and independent forks remain untouched. Project and canonical directory must match. Active workers, recovering leases and in-flight forks reject with RUN_ACTIVE. Successful deletion is idempotent, including after a lost reply. A durable ID-only deletion marker prevents stale resume/fork requests from recreating history (SESSION_DELETED). The App retains its archive until remote acknowledgement and local cleanup succeed.
- session.title.generate({sessionId,model,credential}) -> {title:string|null}. Requires `session.title` capability and an idle session. Runs a bounded read-only model request in a separate worker without tools or a workspace lease; it never changes the title by itself. Does not serialize later RPCs behind the model response. Errors/timeouts leave the existing name intact.
- session.title.cancel({sessionId}) -> {cancelled:true}. Cancels this session's background title worker. Starting or compacting the conversation, deleting the session, and setting a title also cancel it.
- session.title.set({sessionId,title,titleRevision}) -> {updated:boolean}. Persists title control metadata and emits a `session.title` event with a nonnegative integer titleRevision; older revisions are ignored. The App owns title provenance and compare-and-set checks, including protection of manual names. It sends this RPC only after its own title has been saved. Snapshots include optional titleRevision.
- session.list({}) -> {sessions:[{sessionId,cwd,projectId,title,status,latestSeq,updatedAt}]}.
- session.read({sessionId}) -> snapshot.
- session.subscribe({sessionId}) -> {snapshot}. Attaches the connection and sends an authoritative recent page, followed by live events. No event replay or model execution occurs. Sequence numbers are monotonic across restart, with reserved ranges allowing gaps after daemon restart; clients replace their state with this snapshot.
- session.history({sessionId,before?:string,after?:string,limit?:number}) -> {snapshot}. Requires `session.history`. Reads the active native Pi branch: default 40 messages, maximum 100, with a 512 KiB page budget. Cursors are native entry IDs, exclusively before or after the requested entry. With neither cursor, returns the latest page including its uncommitted live tail. Replaces the phone's current reading window; it does not accumulate every page. No messages are deleted from Pi. Invalid or stale cursors return INVALID_CURSOR.
- session.detail({sessionId,detailRef,field?:'input'|'output'|'diff',offset?:number,limit?:number}) -> {detail:{detailRef,field,text,nextOffset,hasMore,diff?,mimeType?}}. Requires `session.detail`. Reads the referenced original native content; `detailRef` is `<entryId>:<contentIndex>` (or `:all` for an oversized envelope). Offsets count JavaScript UTF-16 code units; default 16000, maximum 32000 per chunk. Image details return base64 chunks with their MIME type. Tool details return input, recorded output, or the recorded diff, without executing the tool again.
- session.unsubscribe({sessionId}) -> {unsubscribed:true}.
- run.start({sessionId,requestId:string,prompt:string,model,credential}) -> {accepted:true,runId,duplicate:boolean}. requestId is a client-generated UUID or comparable stable ID; reuse only for the same session/prompt/model (including thinkingLevel). Persist acceptance before invoking worker. Same requestId+same payload returns the original runId (even after completion/restart); a different payload returns REQUEST_CONFLICT. Credentials are excluded from persisted payload and hash. One active run per session and canonical cwd; conflicts are RUN_ACTIVE / WORKSPACE_BUSY. Limit global concurrent workers; return CAPACITY_EXCEEDED.
- run.stop({sessionId,runId}) -> {requested:true,runId}. Idempotent. Asks worker to abort model/tools. Emits run.stopped only after exit/ack; hard-kills unresponsive workers. Does not claim rollback of completed side effects.

## Snapshot

{sessionId,cwd,projectId,title,status:'idle'|'running'|'failed'|'interrupted',activeRunId:string|null,latestSeq:number,updatedAt:string,history:{before?:string,after?:string,total:number},messages:[{id,piEntryId?,role:'user'|'assistant',text,runId,createdAt,content?,status?,error?}],lastError?:{code,message}}

Assistant `status` and `content` are required. Status is `streaming`, `completed`, `failed`, or `interrupted`. Content preserves the Pi content order with display blocks: `{type:'text'|'thinking',text}`, `{type:'toolCall',toolCallId,toolName,input?:string,output?:string,status:'running'|'completed'|'failed'|'interrupted'}`, or `{type:'image',mimeType,data}`. Provider signatures and internal metadata remain in Pi and are not projected into App display blocks. Native message IDs are `pi-<entryId>`; `piEntryId` links live messages to committed native entries. Content blocks may carry `detailRef` for on-demand reading. `text` is the derived concatenation of text blocks used for summaries and previews; thinking is never added. Text-only assistant records are not supported. Empty assistant envelopes without text, thinking, tools, images, or errors are omitted from snapshots.

Snapshot contains accumulated partial output and tool execution previews. Tool input previews are bounded to 8,000 characters (plus a truncation marker), incremental output to 8,000 and final output to 16,000. Credentials are removed before previews are clipped. Tool events update the matching content block by `toolCallId` within its run. Tool events arriving before their matching assistant envelope create `tool-<runId>-<toolCallId>` messages with the event's run and creation time; an eventual assistant envelope adopts that execution state without leaving a duplicate. Authoritative content replacements preserve tool status and output already received.

Completed runs settle pending assistant streams; stopped, failed, and interrupted runs settle their pending streams accordingly. Tools lacking a result become interrupted, never falsely successful. Native text is preserved; display previews are bounded (normally 16000 characters per committed text block, 128000 for user text), with full text available via detailRef. The in-memory live tail is bounded to 80 messages / approximately 512 KiB; streaming text is previewed up to 64000 characters per assistant envelope. These are page/cache budgets, never a conversation-lifetime limit and never a reason to stop Pi.

After 20 committed messages and at run termination, `session.history` replaces the latest display window with a native page. A client browsing older pages keeps that window and its scroll anchor while applying live run status. The native file remains append-only under Pi; AgentGo maintains a disposable byte-offset/branch index in memory and does not write a second copy. Partial lines still being written are deferred until complete.

`state.json` atomically stores App control metadata, accepted request hashes, run status, queue, reserved sequence ceiling, and only the latest accepted prompt until Pi commits it. It excludes message history. Control changes are saved before acknowledgement; streaming events are not journaled or fsynced. Transport frames remain bounded to 4 MiB. Real disk-write errors still fail the operation. No automatic replay of interrupted side effects occurs: daemon/worker crashes mark the original active run interrupted, requiring an explicit new turn.
## Event types and data

- session.created: {cwd,projectId,title}
- session.history: {messages,history} (bounded authoritative latest window)
- run.started: {requestId,prompt,model}
- message.delta: {messageId,delta,contentIndex:number,contentType:'text'|'thinking'} (incremental content with an explicit block index and type)
- message.completed: {messageId,text,content:array,status:'completed'|'failed'|'interrupted',error?:string} (authoritative assistant content)
- tool.started: {toolCallId,toolName,input}
- tool.output: {toolCallId,text} (bounded updates)
- tool.completed: {toolCallId,toolName,isError,text} (bounded result)
- run.completed: {}
- run.failed: {code,message}
- run.stopped: {reason:string}
- run.interrupted: {code,message}

Read/bash/edit/write/grep/find/ls execute directly with the remote SSH account permissions. There is no App tool-approval hook or RPC. Only bundled extensions/resources are loaded. Model credentials exist only in the active worker and are released on worker exit after each run. SSH bridge disconnection does not stop an active worker. Daemon crash stops orphan workers through their IPC disconnect handler and marks the run interrupted on restart.

## Entrypoint and runtime

Use the bundled Node executable to run `src/cli.mjs bridge [--environment stable|dev] [--data-dir <absolute-path>]`. bridge starts an independent daemon if needed, connects to a private Unix socket, and forwards JSONL. The environment defaults to stable and selects isolated data and machine-resource directories; an explicit data-dir overrides only the data location. See [runtime and installation](README.md#runtime-and-installation). Manual developer command: `node src/cli.mjs daemon --environment dev`. No remote npm/Node installation occurs at runtime. The package installs dependencies only when preparing the release. Supported targets: darwin-arm64 and linux-x64; compatible Node 22 runtime (minimum 22.19.0, exact bundled version pinned by release manifest).

Upgrade: server.shutdownIfIdle({}) -> {stopping:true}, then disconnect all bridges and shut down daemon. Active workers reject with UPGRADE_BUSY. CLI `--version` prints the packaged runtime version; CLI `health` emits runtime/version metadata without loading Pi.

### run.lookup

Params: `{sessionId, requestId}`. Result: `{accepted:true, runId}` or `{accepted:false}`. Reads the durable request index only, including completed/interrupted requests after daemon restart. No model configuration or credential is required. Use on reconnect to resolve a lost run.start acknowledgement before offering another request. It does not restart the task.

Credential-check interpretation: valid=true reports acceptance of the model-list HTTP request carrying this credential. A third-party compatible service may expose its model list publicly; this alone cannot prove access to model generation. UI should label compatible checks as service/model-list connectivity rather than guaranteed billing/model permission.


## Session controls

Capabilities describe available controls: `runs.queue`, `session.usage`, `session.compact`, `session.fork`. Clients validate capabilities before dispatch; this does not enable fallback to an older protocol or snapshot format.

- run.enqueue({sessionId,runId,requestId,prompt,mode:'steer'|'followUp'}) -> {accepted:true,runId,requestId,duplicate:boolean}. Accepts at most 20 pending messages, each at most 32,000 characters, only for the matching active prompt run. Acceptance is atomically saved before worker IPC. The request ID binds session/run/mode/prompt and cannot be reused for different content. No credential is required: the active worker owns its current model credential. Pi steering is delivered between assistant tool turns; follow-up is delivered when the current task has no pending tool calls or steering. Neither mode interrupts a currently executing tool.
- run.queueCancel({sessionId,runId,requestId}) -> {requested:true,requestId}. Requests cancellation of an undelivered item. The authoritative queue changes to cancelled only after worker confirmation. A message Pi has already taken cannot be cancelled or re-enqueued.
- run.lookup additionally returns kind:'queue'|'compact' for these requests. Queue requests include status (or 'settled' when outside the bounded visible queue history). A lost acknowledgement is resolved with the original request ID; no implicit resend with a new ID.
- session.compact({sessionId,requestId,model,credential,customInstructions?}) -> {accepted:true,runId,duplicate:boolean}. Idle sessions only; deduplicated as a run. It loads the actual saved Pi session and asks the selected model to compact it, so this operation may consume tokens. Its run.started includes operation:'compact' and must not create a user chat bubble. run.stop also stops compaction. Credentials remain private worker IPC only.
- session.fork({sourceSessionId,targetSessionId,messageId,projectId?,title?}) -> {snapshot,draft,duplicate:boolean}. Idle source only. Selects a historical user message and makes a new independent App/Pi session with the context immediately before it; its text becomes an editable draft. The original transcript and Pi file remain unchanged. Context is built from actual SDK branch entries including compaction summaries and tool results, never reconstructed from display previews. A durable Pi entry ID is required; prompt text and list position are never used to guess an entry. A target ID is reusable only for the same source/message; creation is staged and renamed atomically before publication. No model request occurs when forking.

Snapshots add:

- queue: [{requestId,runId,mode,prompt,status:'queued'|'delivered'|'cancelled'|'failed'|'interrupted',messageId,error?}]. delivered means Pi consumed the user input, not that its answer or side effects completed. Pending items are durable but are never automatically replayed after worker/daemon interruption. Terminal runs mark any unconsumed item failed or interrupted with a visible explanation. The snapshot retains pending items plus a bounded settled history; the durable request index retains all accepted IDs.
- usage?: {tokens:{input,output,cacheRead,cacheWrite,total},cost:number,contextUsage?:{tokens:number|null,contextWindow:number,percent:number|null}}. Session totals include stored assistant/tool/compaction usage. Cost is Pi's estimated USD cost, not an invoice. A null context count/percentage after compaction remains unknown until trustworthy new usage is available. Usage is absent before a runtime has reported it.
- activity: {type:'idle'|'compacting'|'retrying',attempt?,maxAttempts?,delayMs?,message?,summary?,tokensBefore?,tokensAfter?}. Retry delay is milliseconds. Retained compaction summary is bounded to 8,000 characters. Terminal runs clear active activity; metadata never claims a running retry after restart.
- User messages may include piEntryId, a stable internal history anchor, and requestId for delivered queued messages. App fork requests use the canonical visible `pi-<entryId>` message id.
- Fork snapshots include fork:{sourceSessionId,messageId,draft}. Draft text is not a submitted message.

Additional ordered events:

- session.queue: {queue,request?}. Full authoritative queue replacement. Optional request is durable deduplication metadata and can be ignored by clients.
- session.usage: {usage}. Full usage replacement.
- session.activity: {activity}. Full activity replacement.
- message.user: {messageId,text,requestId?}. Adds a consumed queued user input exactly once; initial run prompts still come from run.started.
- message.context: {messageId,piEntryId}. Adds a durable context anchor after Pi persists a user or assistant message.

All additions use the existing session sequence and resume boundary. Snapshots also include bounded queue/metadata. Queuing immediately before a worker exits can be accepted but subsequently settle as unexecuted; UI must show that outcome instead of silently dropping text.


## File changes, image input and Markdown commands

These features advertise capabilities tools.diff, input.images and session.resources.

- tool.completed may include diff:{path,patch,added,removed,truncated}. patch is a standard unified patch for this single successful edit/write call, not a working-tree Git diff. edit uses the actual Pi result patch; write captures bounded ordinary UTF-8 file contents inside Pi's file mutation lock. Pi tool-result details retain the recorded diff across restart and fork. History pages carry path/count metadata; session.detail reads the patch on demand. Preview patches are limited to 32 KiB; unavailable/binary/oversize/expensive previews have an empty patch and truncated:true. Counts are full recorded patch counts before clipping. Error results do not claim a successful change. Current model credentials are redacted before any clipping.
- run.start and run.enqueue accept optional images:[{path,mimeType}]. Paths are absolute uploaded remote files. Supported formats are PNG, JPEG, WebP and GIF, verified by file signatures; max 10 files, each 20 MiB, total 32 MiB. File references participate in request identity; retries with the same accepted ID do not reread or resubmit the files. INVALID_IMAGES rejects invalid/unreadable files before durable acceptance. Workers reopen bounded regular files and send actual Pi image content to prompt/steer/followUp, without inline base64 in submission frames. Reading a saved image uses session.detail chunks. Unsupported vision models fail with IMAGE_MODEL_UNSUPPORTED (or an explicit failed queue item), rather than silently treating a picture as path text. The Pi context retains the actual image input; App control/live events only retain images reference metadata on initial user messages, delivered queued messages and queue items.
- session.resources({sessionId}) -> {resources:[{id,kind:'skill'|'prompt',name,description,path,command}]}. Discovers bounded Markdown resources from project .pi/skills and .pi/prompts, then the selected environment's machine skills/prompts (stable: ~/.pi/agent; dev: ~/.agentgo-dev/.pi/agent), plus bundled skills/. Project resources win name collisions, followed by machine resources, then bundled skills. Each file is at most 128 KiB, at most 256 resources and 2 MiB combined. Returned commands are /skill:name and /template-name. Selecting a resource in the App inserts its command into an editable draft; only sending invokes actual Pi skill/template expansion (including template arguments). The same Markdown resources are available to Pi's resource loader during execution. Project/global JS extensions, package manifests and project settings are not loaded by this entry point. There is no arbitrary file-read RPC or automatic command execution on selection.


### 本地助手任务

握手增加 `jobs.command`、`runs.read`、`directory.verify`。`directory.verify {cwd}` 返回经 realpath 验证的绝对目录。

- `command.start {jobId, sourceSessionId, command, cwd?, timeoutSeconds?}`：持久化后启动独立 shell 任务，不调用模型；相同 jobId 和内容幂等，不同内容拒绝。
- `command.read {jobId, offset?, limit?}`：返回 commandJob，包括 status、output、nextOffset、hasMore、exitCode、error；offset 为 JS 字符游标，limit 最大 16000，远端输出最多保存 2 MiB，截断会标明。
- `command.cancel {jobId}`：向对应 worker 发取消请求；cancel_requested 不代表进程已退出。
- `run.read {sessionId, requestId, offset?, limit?}`：返回 delegatedRun，只读取指定请求绑定的 runId，后续会话运行不会覆盖它的完成状态。取消委派使用现有 `run.stop {sessionId, runId}`，不以当前活动任务替代 runId。

命令数据位于远端 data/command-jobs；SSH 断开不终止任务，worker 独立保存输出和终态。App 仅保存任务定位记录，不自动重放中断或结果未确认的操作。手机退到后台会停止本地模型循环，远端已接受任务继续执行；回到前台后用 read_job/wait_jobs 同步。Pi 委派读取原生会话记录及独立的运行控制状态，远端 daemon 重启时按原有协议标记中断。
