# Developing AgentGo from AgentGo

Read this only when AgentGo itself is the target repository. Reinspect its current product configuration and README before using these commands; they describe this repository's workflow, not every HarmonyOS app.

## Keep the controller separate

| Role | Bundle | Remote state | Machine resources |
| --- | --- | --- | --- |
| Stable controller | `com.nervlet.agentgo` | `~/.agentgo/remote` | `~/.pi/agent` |
| Development target | `com.nervlet.agentgo.dev` | `~/.agentgo-dev/remote` | `~/.agentgo-dev/.pi/agent` |

The installed apps have separate local data and credentials. Remote processes, sessions, plugin settings, and jobs are separated by environment. Dev does not automatically inherit stable history or credentials. The actual SSH user and project directory are unchanged; project `AGENTS.md`, `.pi` resources, and code remain shared if both apps choose the same checkout. Use separate Git worktrees for concurrent edits.

Both products may be debug builds. Bundle identity, not the debug flag, selects the remote environment. Keep stable AgentGo and its SSH tunnel running while building and installing Dev. Do not install a stable package through the connection it is carrying.

## Repository build and install path

Use the selected checkout; do not assume a particular host name, home directory, branch, or signing profile exists. Verify that `build-profile.json5` defines the `dev` product and `entry@dev` target while preserving the stable signing setup. Follow the README for initial dependency and UI asset preparation.

When dependencies or bundled remote sources changed:

```sh
npm ci --prefix packages/mobile-agent
node scripts/prepare-agent-runtime.mjs
```

Build and install using the repository's identity checks:

```sh
node scripts/build-hap.mjs --product dev
node scripts/dev-device.mjs --target 127.0.0.1:13379 connect
node scripts/dev-device.mjs --target 127.0.0.1:13379 install \
  entry/build/dev/outputs/dev/entry-dev-signed.hap
```

Replace the example port with the verified mapping. The installer accepts only the Dev entry debug package. Do not bypass a failed identity check by switching to an unchecked installation command. `--compile-only` is for compilation checks and is not evidence of a complete deployable app.

After coordinating the phone interaction:

```sh
node scripts/dev-device.mjs --target 127.0.0.1:13379 start
node scripts/dev-device.mjs --target 127.0.0.1:13379 logs
```

The `dev` product requires its own AGC debug profile for `com.nervlet.agentgo.dev` and the intended phone. A compatible certificate may be reused without reusing the stable app's profile. Signing material stays outside the repository. Dev's membership integration is disabled by default; do not enable production account or payment services just to test development changes.

## Acceptance

Verify the requested Dev behavior and confirm stable AgentGo still opens its existing workspace. For changes to environment isolation, use a temporary Dev session to check creation/read/deletion without touching stable session records. Preserve stable app data, SSH credentials, project code, and the reusable forwarding rule. Report any unperformed real-device or foldable checks explicitly.
