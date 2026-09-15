# Nervlet Remote protocol v1

Transport: UTF-8 JSONL over an SSH exec channel without a PTY. stdout is protocol only. Every request and response includes v: 1 and a nonempty string id (max 160 characters). Requests use {v,id,method,params}; success responses use {v,id,result}; failures use {v,id,error:{code,message}}. Events use {v:1,event:{sessionId,runId,seq,type,time,data}}. time is ISO-8601; seq is a strictly increasing integer per session. runId may be null for session events.

Credentials occur only in run.start and credentials.check request bodies, never response/events/journal/command line. Secret values are not request-deduplication material. Models: {provider:string,modelId:string,baseUrl?:string,thinkingLevel?:"off"|"minimal"|"low"|"medium"|"high"|"xhigh"|"max",config?:{region?:string,azureDeployment?:string,azureApiVersion?:string,cloudflareAccountId?:string,cloudflareGatewayId?:string}}, restricted to the 39 API-Key-capable providers in src/provider-catalog.mjs. A nonempty baseUrl must be an absolute HTTPS URL (HTTP allowed only for loopback), without embedded credentials, query or fragment. An empty optional baseUrl preserves the provider's native model endpoint; Azure requires an explicit endpoint. Only the selected provider's public config fields are accepted, and configured defaults are applied. These fields may be persisted with the model selection and must not contain credentials. Changing provider, endpoint or public configuration requires the App to supply the key again. API key credential: {apiKey:string}. OAuth-only openai-codex is not supported. Radius accepts modelId:"auto" to select a model from its bounded authenticated directory at run start.

## Methods

- hello({protocolVersion:1}) -> {protocolVersion:1,version:string,pid:number,capabilities:string[]}. Reject incompatible version with PROTOCOL_MISMATCH. Must be the first request on each connection.
- plugins.list({}) -> {plugins:[{id,name,version,description,enabled:boolean}]}. Only maintained bundled plugins; no install endpoint.
- credentials.check({model,credential}) -> {valid:true,checkedAt:string,modelAvailable:boolean}. Non-generating model-list request; no paid inference. Errors use AUTH_FAILED, MODEL_NOT_FOUND, NETWORK_ERROR, UNSUPPORTED_VALIDATION. An endpoint that does not offer a model list cannot be reported as validated.
- session.ensure({sessionId:string,cwd:string,projectId?:string,title?:string}) -> snapshot. sessionId is a stable App-assigned identifier matching [A-Za-z0-9_-]{1,100}. cwd must exist and be absolute; ~ and ~/ are expanded to the remote user home. Existing IDs must retain the same canonical cwd; conflict is SESSION_CONFLICT. No model credentials required.
- session.resume({sessionId,cwd,projectId?,title?}) -> {snapshot}. Available when hello includes `sessions.resume`. Atomically ensure the session and subscribe this connection. Sends one authoritative snapshot, then only live events with seq > snapshot.latestSeq; no history event replay or second snapshot. There is no await gap between creating/reading the session, subscribing, and sending the snapshot response. Resuming preserves the active run and its output and never starts a model or repeats a tool operation. Existing session.ensure/session.subscribe remain supported for older clients.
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

Upgrade: server.shutdownIfIdle({}) -> {stopping:true}, then disconnect all bridges and shut down daemon. Active workers reject with UPGRADE_BUSY. hello additionally returns sdkReady:boolean. CLI --version prints 0.1.6; CLI health emits runtime/version metadata without loading Pi.

### run.lookup

Params: `{sessionId, requestId}`. Result: `{accepted:true, runId}` or `{accepted:false}`. Reads the durable request index only, including completed/interrupted requests after daemon restart. No model configuration or credential is required. Use on reconnect to resolve a lost run.start acknowledgement before offering another request. It does not restart the task.

Credential-check interpretation: valid=true reports acceptance of the model-list HTTP request carrying this credential. A third-party compatible service may expose its model list publicly; this alone cannot prove access to model generation. UI should label compatible checks as service/model-list connectivity rather than guaranteed billing/model permission.
