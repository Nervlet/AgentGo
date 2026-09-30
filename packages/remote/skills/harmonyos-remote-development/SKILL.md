---
name: harmonyos-remote-development
description: Develop the user's HarmonyOS app on an SSH build host and install it on their phone through AgentGo. Use for creating or changing a HarmonyOS project, preparing its SDK and command-line tools, signing a debug HAP, or connecting HDC through a remote port mapping.
---

# HarmonyOS Remote Development

Help AgentGo users build and test their own HarmonyOS apps. Work in the user's selected project on the SSH machine; AgentGo provides the conversation and the phone's SSH tunnel. The target app has its own source, bundle identity, build configuration, and signing credentials.

## Establish the user's project

- For an existing project, inspect its instructions, Git state, build scripts, product/module definitions, SDK requirements, and signing setup.
- For a new app, use the user's target directory and app identity, then scaffold from an official template supported by the selected SDK. Ask only for missing choices that block the requested work.
- Resolve host, paths, versions, and device details from the current session and project. Do not assume the AgentGo source repository, maintainer scripts, or development products are present.
- Keep AgentGo, which carries the connection, separate from the app being installed. If a separate test app is needed, configure its own bundle and matching signing profile in the user's project.

## Prepare and build

Read [Headless build setup](references/headless-build.md) when the host needs SDK/dependency setup or signing diagnosis. Reuse a compatible toolchain; otherwise install the matching official Command Line Tools and required SDK components in the user's chosen directory. A graphical IDE is optional.

Make the requested changes and run the project's relevant checks. Use its own build workflow and lockfiles. Preserve unrelated edits and existing signing configuration.

Build a signed debug HAP for the selected product and device. If signing materials or device enrollment are missing, complete the independent code/build work and identify what the user must provide or do. Keep signing secrets out of Git and chat.

Inspect the artifact's embedded bundle, module, version, and debug flag against the intended app. A filename containing `dev` or `signed` is not proof. Do not replace the AgentGo instance carrying the tunnel.

## Connect and test

Read [Device tunnel and verification](references/device-tunnel.md) to connect the phone through a remote SSH port mapping and HDC. Reuse a matching mapping. Use port-management tools only if available in this session; otherwise guide the user through the selected machine's Ports pane in AgentGo. Do not assume a remote shell can configure the phone's App UI.

Install only after the intended HDC target is connected. Coordinate brief device interaction if the user is using the phone. Verify the requested behavior using device tools or user feedback, following the target project's requirements. Check folding and resizing when the change affects those layouts.

Report build/signing, installation, launch, and functional verification separately, in the user's language. State any checks that remain unverified. Return to AgentGo when needed to maintain the tunnel, and retain reusable mappings. Remove only task-created temporary data; never clear an installed app's data to make an update succeed.
