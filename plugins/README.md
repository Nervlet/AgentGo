# Plugins

Cloudflare Tunnel (`cloudflare-tunnel`) is an App-side connection plugin, not a remote Pi extension. Its ArkTS configuration/runtime lives in `entry/src/main/ets/core/cloudflare/`; the strict WSS carrier lives in `entry/src/main/cpp/ssh/`. It must be available **before** SSH connects. It ships in the HAP, is disabled by default, and is configured separately for each saved SSH host. The remote machine runs a separately installed `cloudflared` connector. No plugin download or arbitrary code loading is introduced.

Only public configuration, enable/disable, and saved-route handshake testing are available to App tools. Both parts of the Access Service Token remain in encrypted App storage and are accepted only by the dedicated settings form. Existing SSH sessions retain their original route when settings change. Clearing the local token is not Cloudflare-side revocation.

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
  unmarked history is not renamed automatically. Settings and Agent tools share the
  same plugin service; explicit regeneration is available in session management.

Keep dependencies and lockfiles with each package. Runtime preparation bundles these
dependencies and the package sources; remote machines never run npm to activate a
built-in plugin. Future plugins should expose validated configuration and public
status without returning stored credentials.

## Curated third-party MCP packages

Settings → Plugins → Curated third-party plugins selects a saved SSH host, installs
Web Access or Browser Use, enables it, and checks for approved updates. The phone
has no Node/Python process environment: its global assistant uses the selected
host's authenticated SSH management channel. Project Pi sessions on that host
connect to the same managed services over standard loopback HTTP MCP. Both expose
tools only through Codemode and coexist with machine-owned `mcp.json` entries.

- Web Access uses the community [nicobailon/pi-web-access](https://github.com/nicobailon/pi-web-access)
  standard MCP CLI, pinned to 0.36.0. It is curated by AgentGo, not an official Pi
  project. The npm lock fixes transitive versions and integrity; no npm lifecycle
  scripts run. Its search and extraction use upstream code, with a keyless default
  DuckDuckGo-first search route with Exa fallback and the selected host's network proxy. Providers can be rate
  limited; use Browser Use for pages requiring interaction. Model keys are not
  inherited by plugin processes.
- Browser Use uses the official [browser-use/browser-use](https://github.com/browser-use/browser-use)
  Python MCP server, pinned to 0.13.10. The thin `server.py` configures a local
  headless Chrome, telemetry off, automatic extension downloads off, and a private profile per conversation. It does
  not launch the upstream second-model agent or extraction tools. Tabs survive
  successive Pi runs; idle processes close after ten minutes, while profiles,
  cookies, and downloads remain in private host storage. Different conversations
  do not share login profiles. Persistent cookies survive server restart; websites
  can still expire logins. There is no login UI or cookie import in this version.

Supported hosts are macOS ARM64 and Linux x64. Installation downloads checksum
verified uv, managed Python 3.12, locked Python wheels, and Chrome for Testing;
neither a desktop nor a display server is required. Linux must provide Chrome's
shared libraries and `tar`/`unzip`. If startup verification fails, install the OS
dependencies on that host and retry. Prefer a normal SSH user. Root connections
require the explicit no-sandbox checkbox; AgentGo never disables Chrome's sandbox
automatically. Browser processes use the selected host's HTTP proxy.

Data lives under the environment's remote data directory in `plugins/curated/`.
Settings, profiles, jobs, and release trees have private permissions. A durable tool
job belongs to its originating global conversation. A repeated operation ID reads
the original receipt; an interrupted browser action is never replayed automatically.
Screenshots return MCP image blocks to the model, rather than base64 inside text.

## Independent plugin updates

`catalog.json` records wrapper versions, upstream versions, minimum remote runtime,
adapter format, exact files, and SHA-256. `browser-assets.json` pins uv/Chrome for
both platforms. Upstream updates require review, a wrapper version bump, refreshed
locks/assets, and installation/tool/profile checks. Clients never install an
unreviewed upstream `latest` version.

After editing approved packages, run:

```sh
node scripts/prepare-curated-catalog.mjs
node scripts/ci/publish-curated-plugins.mjs
```

The second command only prepares a reviewable payload under the ignored runtime
cache. `--publish` uploads an immutable `plugins-<SHA256>` release to
`Nervlet/AgentGo-runtime`, verifies public downloads, then atomically advances
`main/plugins/catalog.json`. It uses the existing runtime publication token or
authenticated `gh`. The manual `Publish curated plugins` workflow does the same.
Repeated publication reuses verified assets; changed same-version content and
downgrades are rejected. No HAP publication is involved.

The UI's **Check updates** reads that catalog, while the bundled approved catalog
allows first installation without the update endpoint. **Install/Update** downloads
to a fresh directory and checks MCP/engine startup before waiting for host tasks,
phone agent leases, and plugin calls to finish. Only then is the active version
pointer changed. Failed checks preserve the old version, enablement, and profiles;
the previous installation remains on disk. An interrupted install needs a manual
retry. Browser engine changes back up profiles before activation. Runtime/adapter
incompatibility requires an App update; ordinary approved plugin updates do not.
