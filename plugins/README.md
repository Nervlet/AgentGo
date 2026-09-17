# Built-in Pi packages

Each directory under `packages/` is independently packaged and declares its Pi
extension entry points in `package.json`. AgentGo loads only entries in the explicit
remote registry; installing a directory does not enable it automatically.

- `@agentgo/pi-network-proxy`: optional Mihomo proxy service and Pi tools.

Keep dependencies and lockfiles with each package. Runtime preparation bundles these
dependencies and the package sources; remote machines never run npm to activate a
built-in plugin. Future plugins should expose validated configuration and public
status without returning stored credentials.
