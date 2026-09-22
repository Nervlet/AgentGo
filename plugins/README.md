# Built-in Pi packages

Each directory under `packages/` is independently packaged and declares its Pi
extension entry points in `package.json`. AgentGo loads only entries in the explicit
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
