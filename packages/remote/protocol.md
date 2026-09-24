# Nervlet Remote protocol v1

Transport: UTF-8 JSONL over an SSH exec channel without a PTY. stdout is protocol only. Every request and response includes v: 1 and a nonempty string id (max 160 characters). Requests use {v,id,method,params}; success responses use {v,id,result}; failures use {v,id,error:{code,message}}. Events use {v:1,event:{sessionId,runId,seq,type,time,data}}. time is ISO-8601; seq is a strictly increasing integer per session. runId may be null for session events.

Credentials occur only in run.start, session.compact, session.title.generate and credentials.check request bodies, never response/events/journal/command line. Secret values are not request-deduplication material. Models: {provider:string,modelId:string,baseUrl?:string,thinkingLevel?:"off"|"minimal"|"low"|"medium"|"high"|"xhigh"|"max",config?:{region?:string,azureDeployment?:string,azureApiVersion?:string,cloudflareAccountId?:string,cloudflareGatewayId?:string}}, restricted to the 39 API-Key-capable providers in src/provider-catalog.mjs. A nonempty baseUrl must be an absolute HTTPS URL (HTTP allowed only for loopback), without embedded credentials, query or fragment. An empty optional baseUrl preserves the provider's native model endpoint; Azure requires an explicit endpoint. Only the selected provider's public config fields are accepted, and configured defaults are applied. These fields may be persisted with the model selection and must not contain credentials. Changing provider, endpoint or public configuration requires the App to supply the key again. API key credential: {apiKey:string}. OAuth-only openai-codex is not supported. Radius accepts modelId:"auto" to select a model from its bounded authenticated directory at run start.

## Methods

- hello({protocolVersion:1}) -> {protocolVersion:1,version:string,pid:number,capabilities:string[]}. Reject incompatible version with PROTOCOL_MISMATCH. Must be the first request on each connection.
- plugins.list({}) -> {plugins:[{id,name,version,description,enabled:boolean}]}. Only maintained bundled plugins; no install endpoint.
- credentials.check({model,credential}) -> {valid:true,checkedAt:string,modelAvailable:boolean}. Non-generating model-list request; no paid inference. Errors use AUTH_FAILED, MODEL_NOT_FOUND, NETWORK_ERROR, UNSUPPORTED_VALIDATION. An endpoint that does not offer a model list cannot be reported as validated.
- session.ensure({sessionId:string,cwd:string,projectId?:string,title?:string}) -> snapshot. sessionId is a stable App-assigned identifier matching [A-Za-z0-9_-]{1,100}. cwd must exist and be absolute; ~ and ~/ are expanded to the remote user home. Existing IDs must retain the same canonical cwd; conflict is SESSION_CONFLICT. No model credentials required.
- session.resume({sessionId,cwd,projectId?,title?}) -> {snapshot}. Available when hello includes `sessions.resume`. Atomically ensure the session and subscribe this connection. Sends one authoritative snapshot, then only live events with seq > snapshot.latestSeq; no history event replay or second snapshot. There is no await gap between creating/reading the session, subscribing, and sending the snapshot response. Resuming preserves the active run and its output and never starts a model or repeats a tool operation. Existing session.ensure/session.subscribe remain supported for older clients.
- session.delete({sessionId,cwd,projectId}) -> {sessionId,deleted:true}. Requires `session.delete` capability. Deletes the session journal and its isolated Pi directory; project files and independent forks remain untouched. Project and canonical directory must match. Active workers, recovering leases and in-flight forks reject with RUN_ACTIVE. Successful deletion is idempotent, including after a lost reply. A durable ID-only deletion marker prevents stale resume/ensure/fork requests from recreating history (SESSION_DELETED). The App retains its archive until remote acknowledgement and local cleanup succeed.
- session.title.generate({sessionId,model,credential}) -> {title:string|null}. Requires `session.title` capability and an idle session. Runs a bounded read-only model request in a separate worker without tools or a workspace lease; it never changes the title by itself. Does not serialize later RPCs behind the model response. Errors/timeouts leave the existing name intact.
- session.title.cancel({sessionId}) -> {cancelled:true}. Cancels this session's background title worker. Starting or compacting the conversation, deleting the session, and setting a title also cancel it.
- session.title.set({sessionId,title,titleRevision}) -> {updated:boolean}. Persists a `session.title` event with a nonnegative integer titleRevision; older revisions are ignored. The App owns title provenance and compare-and-set checks, including protection of manual names. It sends this RPC only after its own title has been saved. Snapshots include optional titleRevision.
- session.list({}) -> {sessions:[{sessionId,cwd,projectId,title,status,latestSeq,updatedAt}]}.
- session.read({sessionId}) -> snapshot.
- session.subscribe({sessionId,afterSeq:number}) -> {snapshot,replayed:number}. Server attaches this connection, replays events with seq > afterSeq in order, then sends this response. Clients deduplicate by sessionId+seq and replace current state with the returned snapshot. If cursor is too old, return snapshot with replayed:0; snapshot is authoritative. Live events follow. No gap is permitted between replay and live subscription.
- session.unsubscribe({sessionId}) -> {unsubscribed:true}.
- run.start({sessionId,requestId:string,prompt:string,model,credential}) -> {accepted:true,runId,duplicate:boolean}. requestId is a client-generated UUID or comparable stable ID; reuse only for the same session/prompt/model (including thinkingLevel). Persist acceptance before invoking worker. Same requestId+same payload returns the original runId (even after completion/restart); a different payload returns REQUEST_CONFLICT. Credentials are excluded from persisted payload and hash. One active run per session and canonical cwd; conflicts are RUN_ACTIVE / WORKSPACE_BUSY. Limit global concurrent workers; return CAPACITY_EXCEEDED.
- run.stop({sessionId,runId}) -> {requested:true,runId}. Idempotent. Asks worker to abort model/tools. Emits run.stopped only after exit/ack; hard-kills unresponsive workers. Does not claim rollback of completed side effects.

## Snapshot

{sessionId,cwd,projectId,title,status:'idle'|'running'|'failed'|'interrupted',activeRunId:string|null,latestSeq:number,updatedAt:string,messages:[{id,role:'user'|'assistant',text,runId,createdAt,content?,status?,error?}],lastError?:{code,message}}

Assistant `status` is `streaming`, `completed`, `failed`, or `interrupted`. Optional `content` preserves the Pi content order with display blocks: `{type:'text'|'thinking',text}`, `{type:'toolCall',toolCallId,toolName,input?:string,output?:string,status:'running'|'completed'|'failed'|'interrupted'}`, or `{type:'image',mimeType,data}`. Provider signatures and internal metadata are not retained. `text` remains the concatenated text blocks for older clients; thinking is never added to that text. Historical text-only journals remain readable. Empty assistant envelopes without text, thinking, tools, images, or errors are omitted from snapshots.

Snapshot contains accumulated partial output and tool execution previews. Tool input previews are bounded to 8,000 characters (plus a truncation marker), incremental output to 8,000 and final output to 16,000. Credentials are removed before previews are clipped. Tool events update the matching content block by `toolCallId` within its run. Older tool events without a matching assistant envelope create `tool-<runId>-<toolCallId>` messages with the event's run and creation time; an eventual assistant envelope adopts that execution state without leaving a duplicate. Authoritative content replacements preserve tool status and output already received.

Completed runs settle pending assistant streams; stopped, failed, and interrupted runs settle their pending streams accordingly. Tools lacking a result become interrupted (failed on run failure), never falsely successful. New events and accumulated snapshot mutations are checked against 2 MiB; tool updates participate in the snapshot check. Conversation text is not silently truncated. No automatic replay of interrupted side effects. On daemon/worker crash, original active run becomes interrupted and needs an explicit new user turn.

Older journals did not include tool previews in their snapshot budget. On restoration, oversized tool previews are shortened with an explicit notice; if tool metadata alone is excessive, older tool-only envelopes are summarized. The original journal and all user/assistant conversation text remain unchanged. This projection targets 2 MiB; near-limit legacy text plus its migration notice may use up to 3 MiB, below the 4 MiB client frame limit. A stale `session.subscribe` cursor preceding this projection receives `replayed:0` and the authoritative bounded snapshot, so replay cannot reconstruct the oversized display again. `session.resume` continues to return just the authoritative snapshot. Live events after that boundary retain normal sequence semantics.

## Event types and data

- session.created: {cwd,title}
- run.started: {requestId,prompt,model}
- message.delta: {messageId,delta,contentIndex?:number,contentType?:'text'|'thinking'} (incremental content; absent contentType means text)
- message.completed: {messageId,text,content?:array,status?:'completed'|'failed'|'interrupted',error?:string} (authoritative assistant content)
- tool.started: {toolCallId,toolName,input}
- tool.output: {toolCallId,text} (bounded updates)
- tool.completed: {toolCallId,toolName,isError,text} (bounded result)
- run.completed: {}
- run.failed: {code,message}
- run.stopped: {reason:string}
- run.interrupted: {code,message}

Read/bash/edit/write/grep/find/ls execute directly with the remote SSH account permissions. There is no App tool-approval hook or RPC. Only bundled extensions/resources are loaded. Model credentials exist only in the active worker and are released on worker exit after each run. SSH bridge disconnection does not stop an active worker. Daemon crash stops orphan workers through their IPC disconnect handler and marks the run interrupted on restart.

## Entrypoint and runtime

Use the bundled Node executable to run src/cli.mjs bridge --data-dir <absolute-path>. bridge starts an independent daemon if needed, connects to a private Unix socket, and forwards JSONL. Manual developer command: node src/cli.mjs daemon --data-dir <path>. No remote npm/Node installation occurs at runtime. The package installs dependencies only when preparing the release. Supported first-release targets: darwin-arm64 and linux-x64; compatible Node 22 runtime (minimum 22.19.0, exact bundled version pinned by release manifest).

Upgrade: server.shutdownIfIdle({}) -> {stopping:true}, then disconnect all bridges and shut down daemon. Active workers reject with UPGRADE_BUSY. hello additionally returns sdkReady:boolean. CLI --version prints 0.1.8; CLI health emits runtime/version metadata without loading Pi.

### run.lookup

Params: `{sessionId, requestId}`. Result: `{accepted:true, runId}` or `{accepted:false}`. Reads the durable request index only, including completed/interrupted requests after daemon restart. No model configuration or credential is required. Use on reconnect to resolve a lost run.start acknowledgement before offering another request. It does not restart the task.

Credential-check interpretation: valid=true reports acceptance of the model-list HTTP request carrying this credential. A third-party compatible service may expose its model list publicly; this alone cannot prove access to model generation. UI should label compatible checks as service/model-list connectivity rather than guaranteed billing/model permission.


## Session controls (remote 0.1.7)

These additions retain protocol v1. Clients must check individual hello capabilities: `runs.queue`, `session.usage`, `session.compact`, `session.fork`. Older remotes do not support these methods. New clients keep unsupported controls unavailable and still render legacy snapshots.

- run.enqueue({sessionId,runId,requestId,prompt,mode:'steer'|'followUp'}) -> {accepted:true,runId,requestId,duplicate:boolean}. Accepts at most 20 pending messages, each at most 32,000 characters, only for the matching active prompt run. Acceptance is journaled before worker IPC. The request ID binds session/run/mode/prompt and cannot be reused for different content. No credential is required: the active worker owns its current model credential. Pi steering is delivered between assistant tool turns; follow-up is delivered when the current task has no pending tool calls or steering. Neither mode interrupts a currently executing tool.
- run.queueCancel({sessionId,runId,requestId}) -> {requested:true,requestId}. Requests cancellation of an undelivered item. The authoritative queue changes to cancelled only after worker confirmation. A message Pi has already taken cannot be cancelled or re-enqueued.
- run.lookup additionally returns kind:'queue'|'compact' for these requests. Queue requests include status (or 'settled' when outside the bounded visible queue history). A lost acknowledgement is resolved with the original request ID; no implicit resend with a new ID.
- session.compact({sessionId,requestId,model,credential,customInstructions?}) -> {accepted:true,runId,duplicate:boolean}. Idle sessions only; deduplicated as a run. It loads the actual saved Pi session and asks the selected model to compact it, so this operation may consume tokens. Its run.started includes operation:'compact' and must not create a user chat bubble. run.stop also stops compaction. Credentials remain private worker IPC only.
- session.fork({sourceSessionId,targetSessionId,messageId,projectId?,title?}) -> {snapshot,draft,duplicate:boolean}. Idle source only. Selects a historical user message and makes a new independent App/Pi session with the context immediately before it; its text becomes an editable draft. The original transcript and Pi file remain unchanged. Context is built from actual SDK branch entries including compaction summaries and tool results, never reconstructed from display previews. Older App journals without Pi IDs are accepted only when every user message exactly matches the complete ordered active Pi branch. A target ID is reusable only for the same source/message; creation is staged and renamed atomically before publication. No model request occurs when forking.

Snapshots add:

- queue: [{requestId,runId,mode,prompt,status:'queued'|'delivered'|'cancelled'|'failed'|'interrupted',messageId,error?}]. delivered means Pi consumed the user input, not that its answer or side effects completed. Pending items are durable but are never automatically replayed after worker/daemon interruption. Terminal runs mark any unconsumed item failed or interrupted with a visible explanation. The snapshot retains pending items plus a bounded settled history; the durable request index retains all accepted IDs.
- usage?: {tokens:{input,output,cacheRead,cacheWrite,total},cost:number,contextUsage?:{tokens:number|null,contextWindow:number,percent:number|null}}. Session totals include stored assistant/tool/compaction usage. Cost is Pi's estimated USD cost, not an invoice. A null context count/percentage after compaction remains unknown until trustworthy new usage is available. Usage is absent before a runtime has reported it.
- activity: {type:'idle'|'compacting'|'retrying',attempt?,maxAttempts?,delayMs?,message?,summary?,tokensBefore?,tokensAfter?}. Retry delay is milliseconds. Retained compaction summary is bounded to 8,000 characters. Terminal runs clear active activity; metadata never claims a running retry after restart.
- User messages may include piEntryId, a stable internal history anchor, and requestId for delivered queued messages. App fork requests continue to use the normal visible message id.
- Fork snapshots include fork:{sourceSessionId,messageId,draft}. Draft text is not a submitted message.

Additional ordered events:

- session.queue: {queue,request?}. Full authoritative queue replacement. Optional request is durable deduplication metadata and can be ignored by clients.
- session.usage: {usage}. Full usage replacement.
- session.activity: {activity}. Full activity replacement.
- message.user: {messageId,text,requestId?}. Adds a consumed queued user input exactly once; initial run prompts still come from run.started.
- message.context: {messageId,piEntryId}. Adds a durable context anchor after Pi persists a user message.
- session.forked: {messages,fork}. Initial target transcript, immediately following session.created.

All additions use the existing session sequence and resume boundary. Snapshot limits include queue/metadata. Queuing immediately before a worker exits can be accepted but subsequently settle as unexecuted; UI must show that outcome instead of silently dropping text.


## File changes, image input and Markdown commands (remote 0.1.8)

These additions retain protocol v1 and advertise capabilities tools.diff, input.images and session.resources.

- tool.completed may include diff:{path,patch,added,removed,truncated}. patch is a standard unified patch for this single successful edit/write call, not a working-tree Git diff. edit uses the actual Pi result patch; write captures bounded ordinary UTF-8 file contents inside Pi's file mutation lock. Snapshots retain diff on the matching toolCall content block, including after replay and fork. Preview patches are limited to 32 KiB; unavailable/binary/oversize/expensive previews have an empty patch and truncated:true. Counts are full recorded patch counts before clipping. Error results do not claim a successful change. Current model credentials are redacted before any clipping.
- run.start and run.enqueue accept optional images:[{path,mimeType}]. Paths are absolute uploaded remote files. Supported formats are PNG, JPEG, WebP and GIF, verified by file signatures; max 10 files, each 20 MiB, total 32 MiB. File references participate in request identity; retries with the same accepted ID do not reread or resubmit the files. INVALID_IMAGES rejects invalid/unreadable files before durable acceptance. Workers reopen bounded regular files and send actual Pi image content to prompt/steer/followUp, never base64 in App frames. Unsupported vision models fail with IMAGE_MODEL_UNSUPPORTED (or an explicit failed queue item), rather than silently treating a picture as path text. The Pi context retains the actual image input; App events/journals only retain images reference metadata on initial user messages, delivered queued messages and queue items.
- session.resources({sessionId}) -> {resources:[{id,kind:'skill'|'prompt',name,description,path,command}]}. Discovers bounded Markdown resources from project .pi/skills and .pi/prompts, then ~/.pi/agent/skills and ~/.pi/agent/prompts. Project commands win name collisions. Each file is at most 128 KiB, at most 256 resources and 2 MiB combined. Returned commands are /skill:name and /template-name. Selecting a resource in the App inserts its command into an editable draft; only sending invokes actual Pi skill/template expansion (including template arguments). The same Markdown resources are available to Pi's resource loader during execution. Project/global JS extensions, package manifests and project settings are not loaded by this entry point. There is no arbitrary file-read RPC or automatic command execution on selection.


### 本地助手任务（Remote 0.1.19）

握手增加 `jobs.command`、`runs.read`、`directory.verify`。`directory.verify {cwd}` 返回经 realpath 验证的绝对目录。

- `command.start {jobId, sourceSessionId, command, cwd?, timeoutSeconds?}`：持久化后启动独立 shell 任务，不调用模型；相同 jobId 和内容幂等，不同内容拒绝。
- `command.read {jobId, offset?, limit?}`：返回 commandJob，包括 status、output、nextOffset、hasMore、exitCode、error；offset 为 JS 字符游标，limit 最大 16000，远端输出最多保存 2 MiB，截断会标明。
- `command.cancel {jobId}`：向对应 worker 发取消请求；cancel_requested 不代表进程已退出。
- `run.read {sessionId, requestId, offset?, limit?}`：返回 delegatedRun，只读取指定请求绑定的 runId，后续会话运行不会覆盖它的完成状态。取消委派使用现有 `run.stop {sessionId, runId}`，不以当前活动任务替代 runId。

命令数据位于远端 data/command-jobs；SSH 断开不终止任务，worker 独立保存输出和终态。App 仅保存任务定位记录，不自动重放中断或结果未确认的操作。手机退到后台会停止本地模型循环，远端已接受任务继续执行；回到前台后用 read_job/wait_jobs 同步。Pi 委派继续使用既有远端会话与事件日志，远端 daemon 重启时按原有协议标记中断。
