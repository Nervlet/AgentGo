# Plugins

## Built-in Pi packages

The bundled Pi packages declare their extension entry points in `package.json`.
AgentGo loads only entries in the explicit
remote registry; installing a directory does not enable it automatically.

- `@agentgo/pi-network-proxy`: optional Mihomo proxy service and Pi tools.
- `@agentgo/pi-session-naming`: default-on automatic titles. A single App setting
  controls global and SSH project sessions. The shared core summarizes bounded visible
  text using the selected model and existing credentials/proxy, without tools or a
  workspace lease. The App coordinates ownership and revision checks, then persists
  and synchronizes the result; manual titles always win. The package also exposes a
  standalone Pi adapter, which AgentGo does not load alongside its own coordinator.
  Failed or timed-out requests leave the first-message fallback intact. Existing
  unmarked history is not renamed automatically. The switch lives in Settings → General;
  Settings and Agent tools share the same service. Explicit regeneration is available
  in session management.

Keep dependencies and lockfiles with each package. Runtime preparation bundles these
dependencies and the package sources; remote machines never run npm to activate a
built-in plugin. Future plugins should expose validated configuration and public
status without returning stored credentials.

## Curated third-party MCP packages

Settings → Web Access and Settings → Browser select a saved SSH host; turning the
switch on installs and enables the feature. Updates follow the AgentGo release. The phone's global assistant uses the selected
host's authenticated SSH management channel. Project Pi sessions on that host
connect to the same managed services over standard loopback HTTP MCP. Both expose
tools only through Codemode and coexist with machine-owned `mcp.json` entries.

- Web Access uses the community [nicobailon/pi-web-access](https://github.com/nicobailon/pi-web-access)
  standard MCP CLI, pinned to 0.36.0. It is curated by AgentGo, not an official Pi
  project. The npm lock fixes transitive versions and integrity; no npm lifecycle
  scripts run. Its search and extraction use upstream code, with a keyless default
  DuckDuckGo-first search route with Exa fallback and the selected host's network proxy. Providers can be rate
  limited; use Browser for pages requiring interaction. Model keys are not
  inherited by plugin processes.
- Browser uses [Vercel agent-browser](https://github.com/vercel-labs/agent-browser), pinned to 0.45.0.
  Each conversation has an isolated daemon namespace, a headless Chrome profile,
  and private upload and download directories. Pages are addressed by explicit
  tab IDs. Snapshots include element refs; screenshots support image artifacts,
  including action cards for sign-in. For upload, stage only a user-authorized
  file in the directory returned by `browser_upload_directory`, then attach it
  to a file input on the expected origin (optionally inside an iframe). A site
  may start uploading on attach; there is no automatic submission.
  The new feature must be enabled and signed in to again; previously installed
  browser profiles are left untouched.

Supported hosts are macOS ARM64 and Linux x64 / ARM64 (glibc). Installation uses a
pinned native npm binary and a checksum-verified Chrome for Testing archive; no
Python, graphical desktop, or display server is required. Linux needs Chrome's
shared libraries and `unzip`. Prefer a normal SSH user. Chrome's launch guard
rejects automatic sandbox disabling; on hosts that require it, consent to
no-sandbox explicitly in browser settings. The browser uses the host's configured
HTTP proxy.

Data lives under the environment's remote data directory in `plugins/curated/`.
Settings, profiles, jobs, and release trees have private permissions. A durable tool
job belongs to its originating global conversation. A repeated operation ID reads
the original receipt; an interrupted browser action is never replayed automatically.
Screenshots return MCP image blocks to the model, rather than base64 inside text.

## Bundled plugin updates

Curated plugins ship with the remote runtime used by each AgentGo App release.
There is no separate integration version, online plugin catalog, or plugin release
workflow. `catalog.json` contains upstream pins, adapter format, exact source files,
and SHA-256. `browser-assets.json` pins Chrome for each supported platform.
The private npm manifests have no integration release version; upstream dependency
versions and lockfile integrity remain required.

Review upstream updates periodically during App release preparation. Refresh the
pinned dependencies, locks, and browser assets, then verify installation, tools,
and persistent profiles before preparing and publishing the App's remote runtime.
Runtime preparation regenerates the bundled catalog automatically. For an isolated
catalog refresh, run `node scripts/prepare-curated-catalog.mjs`. Clients never resolve
an upstream `latest` or download integration sources from an online catalog.

First installation starts when the user turns the switch on and enables the feature after verification.
When the App deploys its bundled runtime, installed plugins automatically prepare
any changed content in a fresh directory, including installed but disabled plugins.
Uninstalled plugins remain uninstalled. The settings page shows installation,
enablement, progress, errors, and retry; it does not display dependency versions or
provide a separate update check.

Existing tasks retain their captured installation, tool definitions, and backend.
New tasks use the verified installation. Browser engine changes wait for active
Browser conversations, shown with a **View task** action, then close idle browsers
and back up profiles. A conversation closes its previous backend before another
installation opens the same persistent profile. Failed updates preserve the active
installation, enablement, and login data. The same failed content is not retried
in the background; retry is explicit, while a later App with changed content may
try again. A validated waiting installation resumes after daemon restart only if
it matches the bundled manifest; incomplete work requires retry.

The current and previous installations stay on disk. Older trees are removed after
their tasks and backends release them. Content fingerprints identify installations;
format markers identify schemas and protocol compatibility. Neither needs a manual
integration version bump.
