# AgentGo Remote 0.1.18

Remote is an owner-only Unix-socket service reached through an SSH exec channel without a PTY. The phone uses the stable JSONL protocol in [protocol.md](protocol.md). It does not embed the Pi CLI, pi-server, or a public HTTP listener.

## Modules

- src/cli.mjs: version/health commands, stdio bridge, detached daemon bootstrap.
- src/daemon.mjs and jsonl.mjs: handshake, private socket, request dispatch, event subscription, idle-only shutdown.
- src/event-store.mjs: durable ordered journal, snapshots, request index, interrupted-run recovery.
- src/run-service.mjs and worker-leases.mjs: one run per session, at most three workers, overlapping workspace exclusion, stop and worker-exit coordination.
- src/worker.mjs and worker-runtime.mjs: isolated worker lifecycle and translation of Pi events into the App protocol.
- src/pi-adapter.mjs: the only coding-agent SDK integration point; isolated settings, credentials and session files.
- src/plugins.mjs: maintained bundled project-context metadata.

## Runtime and installation

The runtime is source ESM, so the release entry point is remote/src/cli.mjs; there is no dist build. Release layout: bin/node plus remote/ including its production node_modules. Use a pinned Node 22 release at least 22.19.0 for darwin-arm64 and linux-x64. Local core, actual-SDK and process integration validation used Node 26.3.1; repeat these checks for the bundled release runtime.

Both Pi dependencies are exactly pinned to 0.87.0 in package.json. Installed package identities and versions are checked before running. The adapter was checked against the immutable upstream v0.87.0 source, including ModelRuntime, in-memory CredentialStore, resource loading, message persistence, and tool-call hooks. Source references:

- https://github.com/earendil-works/pi/tree/v0.87.0/packages/coding-agent
- https://pi.dev/docs/latest/sdk
- https://www.npmjs.com/package/@earendil-works/pi-coding-agent

The published Pi 0.87.0 dependencies are installed with npm install --ignore-scripts, and package-lock.json records the complete dependency tree. Keep the lockfile and use npm ci --ignore-scripts for subsequent releases. The actual installed SDK passes check-sdk and the direct coding-tool integration gate. Preserve third-party licenses with the release and repeat these checks using the bundled Node and each target platform. No user account or provider Key was read during development.

Commands, from remote/:

~~~sh
node src/cli.mjs --version
node src/cli.mjs health
node src/check-sdk.mjs
node src/cli.mjs bridge --data-dir ~/.agentgo/remote/data
npm test
~~~

The first two commands do not load Pi. hello.sdkReady checks both installed package versions; a missing dependency yields SDK_MISSING on a new run, never an artificial response. Full module-load validation is the release check-sdk command.

## State, disconnection and execution

Data and sockets are owner-only (0700 directories, 0600 records/socket). A short hashed socket path avoids macOS path-length limitations. The bridge can disconnect while the daemon and worker continue. Live events are committed and fsynced before broadcast. A reconnect subscribes from its sequence and receives a complete snapshot; run.lookup resolves an acknowledgement lost after acceptance without requiring the original Key. No run is automatically replayed after a daemon crash. Such runs become interrupted, and their old worker lease blocks overlapping work until that process exits. PID reuse can conservatively block a workspace; no unrelated process is killed to clear that condition.

Read/bash/edit/write/grep/find/ls execute directly with the remote SSH account permissions. No tool approval hook, pending approval state or approval RPC is installed. Stop requests Pi abort, then kills the worker process group after five seconds if necessary. Pi abort handles its currently executing tool processes; deliberately daemonized external programs are not an OS sandbox guarantee. A lost daemon IPC causes the worker to abort and self-terminate; losing only the phone bridge does not.

server.shutdownIfIdle rejects active tasks and recovering worker leases. Installation of a new version can happen ahead of time, but switching daemons requires idle. The startup lock uses atomically published owner metadata and serializes stale-lock cleanup. If a process dies specifically while holding the short-lived reaper guard, startup fails closed; verify the recorded process is dead before manually removing that guard. Never delete an active lock to force an upgrade.

## Credentials and resources

The App supplies an explicit API Key, or a short-lived OAuth access token for the OAuth-only openai-codex provider. It travels inside SSH and local IPC, is not placed in argv, journal, credential files or tool environment, and disappears when the per-run worker exits. Inherited model environment, NODE_OPTIONS, old Pi auth.json/models.json and user packages are excluded. Known-Key redaction also covers split streaming tokens and finalized Pi messages. This protects application storage; it does not isolate the task from a trusted SSH account's OS privileges or hide process memory from that account.

Only inline maintained extension factories load. Resource discovery uses a separate empty project with all external resource types disabled; the selected project's AGENTS.md is read as bounded text. Other user plugins, skills, account settings, and global context are not discovered. Remote OAuth login/refresh, remote credential persistence and external plugin installation are not implemented.

All 40 API-Key-capable providers in the pinned Pi SDK and the OAuth-only `openai-codex` provider are available through `src/provider-catalog.mjs`; arbitrary OpenAI-compatible providers are excluded. Pi's native protocol, reasoning, limits, authentication headers and model-specific endpoints remain intact. An empty optional endpoint keeps the native model endpoint. Azure requires an explicit resource endpoint and supports deployment/API-version configuration; Cloudflare requires account/gateway identifiers; Bedrock uses a bearer key and explicit region; Vertex uses its Express API Key path. These public configuration fields are scoped to the request, while the key stays in memory. Providers such as GitHub Copilot still require the token type accepted by their native API; ordinary GitHub personal access tokens are not a replacement.

Codex uses only `https://chatgpt.com/backend-api` and the pinned Pi Codex model catalog. The App must require the `credentials.oauth.openai-codex` hello capability before sending OAuth credentials. Its credential envelope is `{apiKey,authType:"oauth",accountId,expiresAt}`, where `apiKey` is the access token and `expiresAt` is Unix time in milliseconds. Refresh tokens and additional credential fields are rejected. JWT shape, account association and the earlier of JWT/broker expiry are checked before worker creation and each subsequent request; OpenAI verifies token authenticity. Pi's native Codex transport and headers are retained, with a per-worker auth adapter for the phone-managed token because the OAuth-only provider does not accept `setRuntimeApiKey` by itself. SSE is explicit so the installed app proxy transport also covers Codex; redirects are rejected. No token is written to auth files or execution journals. The phone refreshes before each new run or manual compaction. Steering/follow-up messages reuse that run's access token; a long run can fail when it expires and must be restarted with refreshed phone credentials. The remote never refreshes tokens.

Radius retrieves its authenticated model directory only when selected, with a 12-second timeout and 1 MiB response limit. Its automatic model selection uses the returned model's endpoint and reasoning capabilities. Directory and inference endpoints are validated before sending credentials. Listing and fetch-based generation reject redirects, and the Bedrock adapter uses its native HTTP transport without redirect forwarding.

Credential checks use documented non-generation model-list requests. An absent model or alias is reported separately from authentication, and providers without a listing endpoint remain unverified without blocking save or execution. The native App catalog is generated with `node scripts/sync-agent-providers.mjs`; `--check` verifies it still matches the pinned Pi models and provider endpoints.

## Limits and verification

Initial bounds are 200 sessions, three workers, 1 MiB incoming frames, 4 MiB socket backpressure, 2 MiB chat snapshot, and 64 MiB/100000 events per journal (terminal status retains reserve space). Tool output previews are bounded. A session that reaches a limit must be replaced with a new session; archive/compaction of the Nervlet journal is a future feature. Pi independently compacts model context.

The remote suite includes the real Unix-socket daemon test and installed-SDK gate. It covers request deduplication/lookup across restart, partial journal recovery, tool execution and stop races, worker initialization cancellation, secret redaction, protocol framing, workspace exclusion and explicit missing SDK errors.

The installed-SDK release gate is tests/pi-sdk.test.mjs. It verifies real factory registration, coding tools and the credential privacy hook without issuing a model generation request. It passes against the installed Pi 0.87.0 packages. Both release gates (SDK and Unix socket) remain required; the core suite passing does not substitute for them.

The process integration test ../tests/agent/remote-e2e.test.mjs starts the real CLI bridge, detached daemon, per-run worker and Pi SDK against a controlled localhost OpenAI-compatible SSE fixture. It verifies a real file write while the first bridge is disconnected, resumes the same run, then executes edit, bash and read without any approval request. The fixture returns a synthetic Key in the assistant output; neither the final snapshot nor any stored file contains that Key. No external provider generation or paid model request was performed.
