---
name: harmonyos-remote-development
description: Prepare a remote build host, install the HarmonyOS SDK, and develop, build, sign, and deploy apps to the user's phone through AgentGo. Use for first-time toolchain setup, HDC access through a reverse SSH port forward, device verification, or developing AgentGo Dev from stable AgentGo.
---

# HarmonyOS Remote Development

Use the SSH machine as the build host and the phone as the runtime device. AgentGo carries the conversation and the reverse SSH tunnel; Huawei's toolchain builds the app and HDC installs it. A desktop IDE is optional for this workflow.

## Establish the target

Inspect the selected project's instructions, Git state, build scripts, product definitions, bundle identity, SDK requirements, and existing signing setup before changing anything. Run commands in the selected SSH project: the remote Pi agent's shell is already on that machine.

Reuse known host, project, product, and device choices from the conversation. Ask only for missing information that blocks the next action. Never reuse example addresses, ports, account IDs, or signing paths as live configuration.

Distinguish the **controller app** that maintains the tunnel from the **target app** being developed. If the target is AgentGo, read [AgentGo self-hosting](references/agentgo-self-hosting.md) before building or installing. A different bundle name separates app data; a different remote runtime directory separates AgentGo session state. Neither separates a shared source checkout: use separate worktrees when two agents edit concurrently.

## Build the requested change

1. Prepare the build environment first. Reuse a compatible installation; on a fresh host, read [Headless build setup](references/headless-build.md), install the matching official Command Line Tools and required SDK components into the user's chosen directory, prepare compatible Java/Node dependencies, and configure the toolchain environment. Verify SDK, Hvigor, ohpm, and HDC availability before building. Resolve versions from the project rather than installing the newest release by default; a graphical IDE is not required for this path.
2. Make the requested code changes and run appropriate checks. Keep logs in a temporary or ignored build directory. Preserve unrelated edits and existing signing configuration.
3. Confirm that the target product has a valid debug signing profile for its bundle and the intended phone. If credentials or device enrollment are missing, complete the independent code/build work and identify the exact user action needed. Keep signing secrets outside tracked files and chat output.
4. Produce a signed HAP. Inspect its embedded bundle name, module, debug flag, and version; a filename containing `dev` or `signed` is not proof. Keep the controller app installed and running. Do not replace it as an implicit part of installing a test build.

## Connect and verify the phone

Read [Device tunnel and verification](references/device-tunnel.md) for the mapping, HDC commands, and recovery steps. Reuse a matching mapping instead of creating duplicates. A remote project agent has shell tools, not the phone's application-management tools: when no app tool is available, ask the user to create or start the mapping in AgentGo's Ports pane. Do not invent a UI tool or claim a mapping exists without checking the connection.

After HDC reports the selected target as connected, install the inspected HAP. Record build success, signing success, installation success, launch success, and functional verification separately. Installation alone does not establish that the app works.

Coordinate the brief phone interaction with the user before opening or manipulating an app if they are using the device. Follow the project's device acceptance requirements. For foldable layouts, verify expanded, folded, and in-place shape changes while preserving the page and any draft. Keep any unavailable checks explicitly pending.

## Finish

Report the target app/product, build artifact, device result, and remaining blockers in the user's language. Return to the controller app when appropriate, and preserve a reusable tunnel unless the user asked for a temporary one. Remove only test records and files created by this task; never clear production app data to make an installation succeed.

The workflow supports development and device testing. AppGallery publication, paid services, account agreements, or replacing the controller app require their own task scope; a skill invocation is not blanket authorization for them.
