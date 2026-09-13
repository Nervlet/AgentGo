# Nervlet Remote protocol v1

Transport: UTF-8 JSONL over an SSH exec channel without a PTY. stdout is protocol only. Every request and response includes v: 1 and a nonempty string id (max 160 characters). Requests use {v,id,method,params}; success responses use {v,id,result}; failures use {v,id,error:{code,message}}. Events use {v:1,event:{sessionId,runId,seq,type,time,data}}. time is ISO-8601; seq is a strictly increasing integer per session. runId may be null for session events.

Credentials occur only in run.start and credentials.check request bodies, never response/events/journal/command line. Secret values are not request-deduplication material. Models: {provider:'anthropic'|'openai'|'openai-compatible',modelId:string,baseUrl?:string}. baseUrl must be an absolute HTTPS URL (HTTP allowed only for loopback). API key credential: {apiKey:string}.

## Methods

- hello({protocolVersion:1}) -> {protocolVersion:1,version:string,pid:number,capabilities:string[]}. Reject incompatible version with PROTOCOL_MISMATCH. Must be the first request on each connection.
- plugins.list({}) -> {plugins:[{id,name,version,description,enabled:boolean}]}. Only maintained bundled plugins; no install endpoint.
- credentials.check({model,credential}) -> {valid:true,checkedAt:string,modelAvailable:boolean}. Non-generating model-list request; no paid inference. Errors use AUTH_FAILED, MODEL_NOT_FOUND, NETWORK_ERROR, UNSUPPORTED_VALIDATION. An endpoint that does not offer a model list cannot be reported as validated.
- session.ensure({sessionId:string,cwd:string,projectId?:string,title?:string}) -> snapshot. sessionId is a stable App-assigned identifier matching [A-Za-z0-9_-]{1,100}. cwd must exist and be absolute; ~ and ~/ are expanded to the remote user home. Existing IDs must retain the same canonical cwd; conflict is SESSION_CONFLICT. No model credentials required.
- session.resume({sessionId,cwd,projectId?,title?}) -> {snapshot}. Available when hello includes `sessions.resume`. Atomically ensure the session and subscribe this connection. Sends one authoritative snapshot, then only live events with seq > snapshot.latestSeq; no history event replay or second snapshot. There is no await gap between creating/reading the session, subscribing, and sending the snapshot response. Resuming preserves the active run and pending approvals and never starts a model or repeats a tool operation. Existing session.ensure/session.subscribe remain supported for older clients.
- session.list({}) -> {sessions:[{sessionId,cwd,projectId,title,status,latestSeq,updatedAt}]}.
- session.read({sessionId}) -> snapshot.
- session.subscribe({sessionId,afterSeq:number}) -> {snapshot,replayed:number}. Server attaches this connection, replays events with seq > afterSeq in order, then sends this response. Clients deduplicate by sessionId+seq and replace current state with the returned snapshot. If cursor is too old, return snapshot with replayed:0; snapshot is authoritative. Live events follow. No gap is permitted between replay and live subscription.
- session.unsubscribe({sessionId}) -> {unsubscribed:true}.
- run.start({sessionId,requestId:string,prompt:string,model,credential}) -> {accepted:true,runId,duplicate:boolean}. requestId is a client-generated UUID or comparable stable ID; reuse only for the same session/prompt/model. Persist acceptance before invoking worker. Same requestId+same payload returns the original runId (even after completion/restart); a different payload returns REQUEST_CONFLICT. Credentials are excluded from persisted payload and hash. One active run per session and canonical cwd; conflicts are RUN_ACTIVE / WORKSPACE_BUSY. Limit global concurrent workers; return CAPACITY_EXCEEDED.
- run.stop({sessionId,runId}) -> {requested:true,runId}. Idempotent. Stops pending approvals and asks worker to abort model/tools. Emits run.stopped only after exit/ack; hard-kills unresponsive workers. Does not claim rollback of completed side effects.
- approval.respond({sessionId,runId,approvalId,decision:'allow'|'deny'}) -> {accepted:true,duplicate:boolean}. Only applies to this exact pending operation/run. Persist decision before delivering it once. Same decision retry succeeds; different retry is APPROVAL_CONFLICT. Completed/aborted runs reject stale approvals with APPROVAL_EXPIRED.

## Snapshot

{sessionId,cwd,projectId,title,status:'idle'|'running'|'waiting_approval'|'failed'|'interrupted',activeRunId:string|null,latestSeq:number,updatedAt:string,messages:[{id,role:'user'|'assistant',text,runId,createdAt}],approvals:[{approvalId,runId,toolCallId,toolName,input,createdAt}],lastError?:{code,message}}

Snapshot contains accumulated assistant text including partial output, all retained conversation messages, and only pending approvals. Older records may be bounded in a future negotiated protocol; v1 does not silently truncate conversation state. No automatic replay of interrupted side effects. On daemon/worker crash, original active run becomes interrupted and needs an explicit new user turn.

## Event types and data

- session.created: {cwd,title}
- run.started: {requestId,prompt,model}
- message.delta: {messageId,delta} (assistant incremental text)
- message.completed: {messageId,text} (authoritative assistant block)
- tool.started: {toolCallId,toolName,input}
- tool.output: {toolCallId,text} (bounded updates)
- tool.completed: {toolCallId,toolName,isError,text} (bounded result)
- approval.requested: {approvalId,toolCallId,toolName,input,createdAt}
- approval.resolved: {approvalId,decision:'allow'|'deny'|'cancel'}
- run.completed: {}
- run.failed: {code,message}
- run.stopped: {reason:string}
- run.interrupted: {code,message}

Read/grep/find/list tools may execute without prompting. Bash/edit/write require an approval at the actual Pi tool-call boundary; this is tool approval, not an OS sandbox. Only bundled extensions/resources are loaded. Model credentials exist only in the active worker and are released on worker exit after each run. SSH bridge disconnection does not stop an active worker. Daemon crash stops orphan workers through their IPC disconnect handler and marks the run interrupted on restart.

## Entrypoint and runtime

Use the bundled Node executable to run src/cli.mjs bridge --data-dir <absolute-path>. bridge starts an independent daemon if needed, connects to a private Unix socket, and forwards JSONL. Manual developer command: node src/cli.mjs daemon --data-dir <path>. No remote npm/Node installation occurs at runtime. The package installs dependencies only when preparing the release. Supported first-release targets: darwin-arm64 and linux-x64; compatible Node 22 runtime (minimum 22.19.0, exact bundled version pinned by release manifest).

Upgrade: server.shutdownIfIdle({}) -> {stopping:true}, then disconnect all bridges and shut down daemon. Active or pending-approval workers reject with UPGRADE_BUSY. hello additionally returns sdkReady:boolean. CLI --version prints 0.1.2; CLI health emits runtime/version metadata without loading Pi.

### run.lookup

Params: `{sessionId, requestId}`. Result: `{accepted:true, runId}` or `{accepted:false}`. Reads the durable request index only, including completed/interrupted requests after daemon restart. No model configuration or credential is required. Use on reconnect to resolve a lost run.start acknowledgement before offering another request. It does not restart the task.

Credential-check interpretation: valid=true reports acceptance of the model-list HTTP request carrying this credential. A third-party compatible service may expose its model list publicly; this alone cannot prove access to model generation. UI should label compatible checks as service/model-list connectivity rather than guaranteed billing/model permission.
