# AgentGo Remote

Remote is an owner-only Unix-socket service reached through an SSH exec channel without a PTY. The phone uses JSONL protocol v3 in [protocol.md](protocol.md). It does not embed the Pi CLI, pi-server, or a public HTTP listener.

## Modules

- src/cli.mjs and maintenance.mjs: version/health commands, explicit idle stop, stdio bridge and detached daemon bootstrap.
- src/protocol.mjs and runtime-version.mjs: API contracts, numeric release ordering and forward-only installed-runtime bootstrap.
- src/daemon.mjs and jsonl.mjs: handshake, private socket, request dispatch, event subscription, idle-only shutdown.
- src/event-store.mjs: atomic control state, bounded live snapshots, request index, interrupted-run recovery.
- src/pi-history.mjs: read-only native Pi history index, cursor pages and on-demand content.
- src/run-service.mjs and control-store.mjs: one run per session, at most three workers, overlapping workspace exclusion, stop and worker-exit coordination.
- src/worker.mjs and worker-runtime.mjs: isolated worker lifecycle and translation of Pi events into the App protocol.
- src/pi-adapter.mjs: the only coding-agent SDK integration point; isolated settings, credentials and session files.
- src/mcp.mjs: Pi built-in Codemode, tool discovery, and machine-owned MCP configuration.
- src/mcp-configuration.mjs: revision-checked native settings management for each SSH device.
- src/session-resources.mjs and instructions.mjs: bounded Markdown resources and machine/project instructions.
- src/plugins.mjs: bundled plugin registry, proxy lifecycle and inline Pi extension factories.

## Runtime and installation

HiShell uses the separate `openharmony-arm64` archive: the pinned JavaScript runtime and dependencies, without a Node executable or Linux native helpers. It requires Harmonybrew's native ARM64 Node.js 26 or later with `node:sqlite`. The app probes this dependency, verifies and uploads the archive over the paired, loopback-only HiShell connection, and launches it with the installed Node. The daemon stores its data and separate SQLite lifetime lock under HiShell's owner-only `files` directory and binds its Unix socket under `cache`. Dev and stable still use separate roots. Network acceleration and the browser plugin are unavailable on this target.

The runtime is source ESM, so the release entry point is packages/remote/src/cli.mjs; there is no dist build. Release layout: bin/node, bin/mihomo, bin/agentgo-subscription, packages/remote/ and plugins/, including their production dependencies. The exact Node release and supported darwin-arm64 / linux-x64 / linux-arm64 targets (Linux requires glibc) are pinned in ../../scripts/prepare-agent-runtime.mjs. Development and plugin tests require Node 22.21+; packaging requires npm 11+ and Go 1.26+ on PATH (or set GO to its executable).

Runtime archives are built in `.agent-runtime-cache/releases/` and copied into the HAP (`rawfile/remote/`) with a format-3 manifest pinning version, archive size and SHA-256. Archives are reproducible tar.xz files (sorted entries, fixed owner, mode and time); type declarations, source maps and dependency docs are pruned, while Pi keeps the README, docs and examples it reads at runtime.

Bootstrap first identifies the SSH host and uses an installed Node as a built-in-only, non-bootstrapping socket transport. A running identical release, or a newer release with compatible application API and capabilities, is reused without opening or uploading the App archive. If no daemon is running, an eligible current/newer installation can be started directly. A genuinely older service triggers preparation of the bundled release: check its exact content-addressed installation first, then upload only missing bytes with resumable transfer and SHA-256 verification. Only installation requires macOS 12+ or Linux kernel 4.18+, glibc 2.28+, tar/xz and a SHA-256 tool. Atomic publication waits for another installer without removing its lock. Preparing a package never stops the service.

Pi dependencies are exactly pinned to 1.10.0 in package.json. Installed package identities and versions are checked before running. The adapter was checked against the immutable upstream v1.10.0 source, including ModelRuntime, in-memory CredentialStore, resource loading, message persistence, and tool-call hooks. Source references:

- https://github.com/earendil-works/pi/tree/v1.10.0/packages/coding-agent
- https://pi.dev/docs/latest/sdk
- https://www.npmjs.com/package/@earendil-works/pi-coding-agent

The adapter explicitly keeps `cacheWarming: 'streaming'` and disposes each run's session. Upgrading Pi does not enable idle cache-warming requests between App runs. Provider profiles are maintained in `src/provider-catalog.mjs`; regenerate the native model catalog with `node scripts/sync-agent-providers.mjs` from the repository root after changing Pi. Mobile builds separately regenerate the native model-origin policy from the pinned mobile Pi catalog.

package-lock.json records the complete dependency tree. Use npm ci --ignore-scripts to install the locked dependencies; preserve third-party licenses and run check-sdk and the coding-tool integration gate using the bundled Node and each target platform.

Commands, from packages/remote/:

~~~sh
node src/cli.mjs --version
node src/cli.mjs health
node src/check-sdk.mjs
node src/cli.mjs bridge --data-dir ~/.agentgo/remote/data
npm test
~~~

The App selects `--environment stable` or `--environment dev` by its bundle identity. The default data directories are `~/.agentgo/remote/data` and `~/.agentgo-dev/remote/data`; each has its own daemon/socket, sessions, deletion records, plugin settings and command jobs. Dev loads machine instructions, skills and prompts from `~/.agentgo-dev/.pi/agent` while stable keeps `~/.pi/agent`. Agent Skills user directories follow the same isolation: Dev uses `~/.agentgo-dev/.agents/skills`, stable uses `~/.agents/skills`. The SSH user home and project directory are unchanged. Workspace exclusion is local to each daemon: use separate Git worktrees for simultaneous edits across environments.

The first two commands do not load Pi. hello.sdkReady checks both installed package versions; a missing dependency yields SDK_MISSING on a new run, never an artificial response. Full module-load validation is the release check-sdk command.

## State, disconnection and execution

Pi's native version-3 JSONL is the only durable conversation transcript, stored under `data/sessions/<sessionId>/pi/`. AgentGo's SQLite control database, `data/control.sqlite3`, stores only request deduplication, run/queue/title metadata, reserved sequence numbers, and a pending prompt until Pi commits it; each control transition is one transaction. There is no second message journal, history-size ceiling, journal compaction, or runtime JSON fallback. The one-time `scripts/migrate-control.mjs` imports legacy `state.json` files and removes them from the runtime path; existing native histories keep their original session IDs and directories. Protocol v3 requires coordinated App/runtime deployment: independently stop older daemons while idle before switching versions.

Data and sockets are owner-only (0700 directories, 0600 records/socket). A short hashed socket path avoids macOS path-length limitations. The bridge can disconnect while the daemon and worker continue. Control changes are atomically saved before acknowledgement; streaming tokens stay in a bounded live cache. A reconnect receives the latest native history page plus pending output. `session.history` pages backward/forward without running the model; `session.detail` reads original tool/text/image content on demand. The phone retains one reading window and keeps older-page scroll state when live events arrive. `run.lookup` resolves acknowledgement loss from the durable request index. No run is automatically replayed after daemon crash: it becomes interrupted, and the old worker lease blocks overlapping work until that process exits. PID reuse can conservatively block a workspace; no unrelated process is killed to clear that condition.

Read/bash/edit/write/grep/find/ls execute directly with the remote SSH account permissions. No tool approval hook, pending approval state or approval RPC is installed. Stop requests Pi abort, then kills the worker process group after five seconds if necessary. Pi abort handles its currently executing tool processes; deliberately daemonized external programs are not an OS sandbox guarantee. A lost daemon IPC causes the worker to abort and self-terminate; losing only the phone bridge does not.

Runtime releases use numeric X.Y.Z independently of the App version. Each release/platform has immutable archive content; same-version hash conflicts fail without replacing the backend. Bump packages/remote/package.json, its lockfile, daemon VERSION and the runtime builder VERSION for remote source, dependency or bundled-plugin changes. The builder rejects changed source fingerprints or archive bytes against its cached same-version release, including forced rebuilds; unchanged inputs reuse verified archives. UI-only App changes do not change Runtime identity. API 1 remains independently required before session/settings operations; incompatible request, snapshot or event semantics require an API bump, while additive operations use capabilities.

When the App carries a newer Runtime, compatible chat, settings and job connections restore immediately. A separate per-SSH-identity coordinator prepares the update and requests idle handover without a confirmation dialog, so live progress, reads and task-stop controls remain available. After installation is ready, maintenance.drain runtimes grant a renewable, connection-owned 15-second lease: new work returns SERVER_UPDATING while accepted requests, reads and cancellation continue. The App reports blocking sessions/commands, releases the lease on background/disconnect, and resumes on foreground. Older runtimes fall back to their idle-maintenance contract. Active tasks, recovering worker leases, command jobs, in-flight admissions and protected plugin work return UPGRADE_BUSY; the coordinator waits without interrupting them. The shutdown carries maintenance:true, the observed PID and targetVersion; the daemon rejects equal or older targets. Acknowledged shutdown is followed by reconnect; other foreground clients attempt one ordinary restore without replaying prompts. With no daemon, a bridge starts the newest verified installation in its own environment/platform, never an older bundled release. Unknown shutdown outcomes are not blindly resubmitted. Transport-v3 legacy services with a valid build/PID and idle-maintenance capability can be upgraded without using their unknown session API; foreground connection fails promptly with old-client stop guidance instead of an indefinite setup spinner. Uninspectable or unmaintainable services are left running.

Manual maintenance remains available: node src/cli.mjs stop --environment dev (or stable). It inspects the existing socket and submits one explicit idle stop; it never bootstraps, retries a shutdown or clears data. No manual confirmation or stop command is required for normal forward upgrades. Devices still using historical Apps without forward-only bootstrap should also be updated; this policy cannot rewrite their old bridge code. Do not remove locks or terminate active workers to force an update.

## Credentials and resources

The App supplies an explicit API Key, or a short-lived OAuth access token for `openai-codex`. It travels inside SSH and local IPC, is not placed in argv, control state, credential files or tool environment, and disappears when the per-run worker exits. Inherited model environment, NODE_OPTIONS, old Pi auth.json/models.json and user packages are excluded. Known-Key redaction also covers split streaming tokens and finalized Pi messages. This protects application storage; it does not isolate the task from a trusted SSH account's OS privileges or hide process memory from that account.

Only inline maintained extension factories load. An isolated resource loader explicitly receives bounded Markdown skills and prompts from the project's `.pi/skills` and `.pi/prompts`, `.agents/skills` in the current directory and its ancestors up to the nearest repository root (including a Worktree `.git` file), and the selected environment's machine resource directories (see above), plus bundled skills from this package's skills/ directory. Skill precedence is cwd-local `.pi`, nearest-to-root project `.agents`, machine `.pi`, machine `.agents`, then bundled. Linked skill directories are followed and canonical paths deduplicated; a skill's references are not listed separately. No project settings, packages or executable extensions are enabled by this discovery. The same catalog drives model discovery and the App's Skills picker. Only skill metadata is included for discovery; explicit `/skill:name` invocation expands the entrypoint, and reference files are read as needed. Machine AGENTS.md and project AGENTS.md are loaded as bounded UTF-8 text. Project settings, package manifests and external extensions are not executed or automatically installed. Model OAuth login/refresh and model credential persistence remain phone-owned; MCP credentials use their separate Pi store described below.

The bundled English `harmonyos-remote-development` skill helps AgentGo users create, change, build, sign, and test their own HarmonyOS apps on an SSH host. SDK setup and HDC device access through reverse SSH forwarding use the user's selected project and environment, with no dependency on AgentGo's source repository or maintainer scripts. Skills and their references are included in both the runtime archive and its source fingerprint; changing them requires preparing a new runtime bundle.

All 41 chat-capable API Key providers in the pinned Pi SDK and the OAuth-only `openai-codex` provider are available through `src/provider-catalog.mjs`; arbitrary OpenAI-compatible providers and classifier-only providers such as TypeSafe are excluded. Pi's native protocol, reasoning, limits, authentication headers and model-specific endpoints remain intact. An empty optional endpoint keeps the native model endpoint. Azure requires an explicit resource endpoint and supports deployment/API-version configuration; Cloudflare requires account/gateway identifiers; Bedrock uses a bearer key and explicit region; Vertex uses its Express API Key path. These public configuration fields are scoped to the request, while the key stays in memory. Providers such as GitHub Copilot still require the token type accepted by their native API; ordinary GitHub personal access tokens are not a replacement.

Codex uses only `https://chatgpt.com/backend-api` and the pinned Pi Codex model catalog. The App must require the `credentials.oauth.openai-codex` hello capability before sending OAuth credentials. Its credential envelope is `{apiKey,authType:"oauth",accountId,expiresAt}`, where `apiKey` is the access token and `expiresAt` is Unix time in milliseconds. Refresh tokens and additional credential fields are rejected. JWT shape, account association and the earlier of JWT/broker expiry are checked before worker creation and each subsequent request; OpenAI verifies token authenticity. Pi's native Codex transport and headers are retained, with a per-worker auth adapter for the phone-managed token because the OAuth-only provider does not accept `setRuntimeApiKey` by itself. SSE is explicit so the installed app proxy transport also covers Codex; redirects are rejected. No token is written to auth files or session files. The phone refreshes before each new run or manual compaction. Steering/follow-up messages reuse that run's access token; a long run can fail when it expires and must be restarted with refreshed phone credentials. The remote never refreshes tokens.


Radius retrieves its authenticated model directory only when selected, with a 12-second timeout and 1 MiB response limit. Its automatic model selection uses the returned model's endpoint and reasoning capabilities. Directory and inference endpoints are validated before sending credentials. Listing and fetch-based generation reject redirects, and the Bedrock adapter uses its native HTTP transport without redirect forwarding.

Credential checks use documented non-generation model-list requests. An absent model or alias is reported separately from authentication, and providers without a listing endpoint remain unverified without blocking save or execution. The native App catalog is generated with `node scripts/sync-agent-providers.mjs`; `--check` verifies it still matches the pinned Pi models and provider endpoints.

## MCP and Codemode

Pi's built-in MCP, Codemode and tool-search extensions load alongside the maintained App extensions. Settings → MCP Services selects the phone or a saved SSH device. Remote HTTP and stdio entries can be added, edited, disabled and removed there; credentials are entered only in native forms. Servers are read from `<resourceHome>/.pi/agent/mcp.json` (normally `~/.pi/agent/mcp.json`; Dev uses its own resource home). For example:

```json
{
  "mcpServers": {
    "docs": { "url": "https://example.com/mcp" },
    "local": { "command": "/absolute/path/to/node", "args": ["/absolute/path/to/server.mjs"] }
  }
}
```

HTTP uses Streamable HTTP; legacy SSE is unsupported. Stdio commands run as the SSH user. Only machine configuration is loaded: opening a project's `.pi/mcp.json` cannot start commands. Configure explicit absolute paths and any required environment in the server entry because workers discard inherited provider secrets. A changed configuration takes effect in the next run. MCP connections and child processes close when the run ends.

Default tool exposure is `codemode`: the model discovers declarations and calls tools inside QuickJS; `deferred` enables Pi's `tool_search`, while `direct` exposes the server tools immediately. Existing coding tools remain active. Script calls follow Pi's normal tool pipeline; completed operations are not rolled back if a later call fails.

Remote MCP OAuth uses Pi's separate machine `mcp-auth.json` and refresh locks. AgentGo does not open an interactive remote MCP login from the phone: authorize the server on that machine using Pi first, or configure its documented Authorization header. This file is independent of the phone's model OAuth storage. Phone MCP settings are separate from remote configuration and are not automatically copied to SSH hosts.

## Limits and verification

Resource budgets include three workers, 1 MiB incoming frames, 4 MiB socket backpressure, and history pages of normally 40 messages / 512 KiB. Full conversation length is not capped by AgentGo. Native history remains subject to available disk/memory and Pi/model context handling; context compaction does not delete recorded history. Tool/text previews are bounded for display, and their original recorded contents can be read in chunks. Session deletion is an explicit operation, separate from sidebar archiving.

The remote suite includes the real Unix-socket daemon test and installed-SDK gate. It covers request deduplication/lookup across restart, atomic control-save failure, partial native lines, large-history pagination, tool execution and stop races, worker initialization cancellation, secret redaction, protocol framing, workspace exclusion and explicit missing SDK errors.

The installed-SDK release gate is tests/pi-sdk.test.mjs. It verifies real factory registration, coding tools and the credential privacy hook without issuing a model generation request. Both release gates (SDK and Unix socket) remain required; the core suite passing does not substitute for them.

The process integration test ../../tests/agent/remote-e2e.test.mjs starts the real CLI bridge, detached daemon, per-run worker and Pi SDK against a controlled localhost OpenAI-compatible SSE fixture. It verifies a real file write while the first bridge is disconnected, resumes the same run, then executes edit, bash and read without any approval request. The fixture returns a synthetic Key in the assistant output; neither the final snapshot nor any stored file contains that Key. No external provider generation or paid model request was performed.

Network proxy subscriptions accept YAML/JSON with a `proxies` list, plain node URI lists, and standard or URL-safe Base64 URI lists (with or without padding). The phone and remote helper use the same pinned Mihomo converter in `plugins/packages/network-proxy/native/`. Every input node must convert successfully; a failed import preserves the saved configuration and running proxy. Imported rules, groups, and external providers are not applied. Encrypted subscriptions require decryption before import; existing node-type and local-file/plugin restrictions still apply.
