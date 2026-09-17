# @agentgo/pi-network-proxy

Optional application-scoped Mihomo networking for Pi. Disabled until configured.
This package is a standard Pi package (`pi.extensions`) and also exports a service
for AgentGo's persistent remote daemon. It never enables TUN, changes system routes,
or installs anything at server startup.

AgentGo shares one managed core among its remote sessions. The daemon starts it
before a worker is forked, supplies proxy settings only to that worker and its
subprocesses, and keeps it running when the phone disconnects. Closing an individual
session does not stop the shared core. Configuration updates require idle workers;
node selection applies to new connections without disconnecting existing streams.

For standalone Pi, install this directory as a local Pi package and set
`AGENTGO_MIHOMO_PATH` to an existing executable. Use `/proxy import /absolute/nodes.yaml`
and `/proxy on`, `/proxy off`, `/proxy status`, `/proxy test`, or `/proxy select NAME`.
Standalone instances own their core for their session lifetime. Set
`AGENTGO_PROXY_DIRECTORY` to separate their saved configurations if desired.

Only Mihomo / Clash YAML containing a `proxies` list is accepted. Full subscription
controller, DNS, routing, rule-provider and TUN settings are ignored. URI / Base64
subscriptions need a provider-generated Clash YAML URL. File-backed certificates,
external plugin programs and proxy chains are not accepted. The server package
contains its dependencies and verified Mihomo executable; no runtime npm install is
required. Mihomo licensing is independent of this package and must be preserved by
distributors.

Rule mode sends listed domestic service domains, `.cn` and private IP ranges
directly; other traffic uses the selected node. It does not download external
GeoIP/GeoSite databases and is not a comprehensive mainland-domain classification.
Global mode applies to Agent traffic only and retains local/private direct rules.

HTTP/SSE provider requests use an explicit proxy transport; proxy-aware SDKs and
shell commands also receive HTTP(S)/ALL_PROXY variables. Git's SSH wrapper changes
only GitHub destinations and preserves SSH authentication and host-key checking.
Programs ignoring proxy settings, Docker daemons and separate browser processes
require their own adapters. This is not transparent interception of arbitrary
network traffic. Custom provider WebSocket transports require compatibility testing.

Subscriptions and generated core configs are owner-readable in a private directory;
public status, tool output and errors exclude subscription URLs and node credentials.
The authenticated proxy and controller listen only on loopback. Subscription updates
use HTTPS with redirects disabled and a 512 KiB response limit.
