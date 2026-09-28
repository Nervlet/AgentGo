# Headless Build Setup

Read this when preparing a build host or diagnosing SDK, dependency, or signing failures.

## Inspect and reuse

Check the host OS/architecture, project SDK targets, lockfiles, toolchain paths, and Java/Node versions. Look for an existing environment file and repository build scripts. Source trusted setup files explicitly; a noninteractive SSH shell may not load the user's interactive profile. Choose the shell intentionally rather than assuming the login shell accepts POSIX syntax.

Huawei Command Line Tools can provide the toolchain without a graphical IDE. Use Huawei's official distribution for the host platform and the project's SDK release. Do not infer that a platform supported by AgentGo's Pi runtime is also supported by a particular Huawei SDK archive. If the required release is unavailable for that host, explain the mismatch and select a supported build machine with the user.

Keep downloads and extracted tools in the user-selected tools directory, not in the project or AgentGo's versioned remote runtime. Inspect archive layout and available official checksums before extraction. Accepting a license or enrolling an account remains a user action when required by the service.

The verified AgentGo setup used Command Line Tools 6.1 on Apple Silicon, JDK 21, and a separate Node installation for repository scripts. This is an example, not a universal version requirement. Inspect the current distribution for its `tool/node` or `tools/node`, `hvigor`, `ohpm`, SDK, and HDC locations.

On a fresh machine, install missing Java/Node prerequisites, download and extract the matching official tools, and check which SDK components are already included. Install any missing project-required components using that release's documented SDK installation mechanism. Configure the environment, install the project's dependencies, and run its build check. Report the installed versions and paths; downloading an archive alone does not mean the environment is ready.

For AgentGo's repository scripts, these are the relevant environment variables:

| Variable | Meaning |
| --- | --- |
| `DEVECO_CLI_CLT_PATH` | Extracted Command Line Tools root |
| `JAVA_HOME` | Compatible JDK home |
| `DEVECO_SDK_HOME` | SDK root, when overriding the detected SDK |
| `OHOS_NDK_HOME` | Native SDK used by SSH and Mihomo dependency builds |

Set `PATH` to the selected tools, and check their versions. Ensure the Native SDK matches the ArkTS/Hvigor toolchain; an unrelated SDK found on `PATH` can break a build that otherwise passes type checking.

## Build

Prefer the repository's wrapper because it may prepare web assets, native libraries, and bundled runtimes. Use the lockfile-compatible dependency command. In an ordinary HarmonyOS project, inspect its Hvigor wrapper and target names before adapting a command such as:

```sh
./hvigorw --mode module -p product=dev -p module=entry@dev \
  -p buildMode=debug assembleHap --no-daemon
```

`dev`, `entry`, and `entry@dev` are examples, not defaults in every project. Use `ohpm install --all` when the project's dependency setup requires it. Capture build output in a temporary log and report the actual artifact path. Do not treat a compile-only build as a complete runnable package when runtime assets are required.

## Debug signing

A debug install needs a compatible certificate/key, a provisioning profile for the **target bundle**, and enrollment of the intended device. A certificate may be reusable; a profile for a different app is not interchangeable. Use existing configuration when valid. Do not delete or rotate a working certificate to resolve a quota issue.

For Hvigor signing, configure the product's `signingConfig` with the keystore, alias, certificate, profile, and protected password material. Keep secrets and local signing paths out of Git. Use private directories and file permissions appropriate to the host (for example, `0700` and `0600` on macOS/Linux). If moving an existing DevEco encrypted-password configuration, its companion `material` files may also be required; copying only the `.p12` may be insufficient. Arrange an authorized secure transfer instead of asking the user to paste passwords into chat.

When AGC registration or a profile is missing, identify the target bundle, required device enrollment, and exact missing configuration. Do not automate acceptance of agreements or silently create a different application identity. An unsigned HAP is useful build evidence but is not ready for device installation.

## Official references

- [Huawei Command Line Tools](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides-V5/ide-commandline-get-V5) describes the command-line tool collection; select the documentation version matching the installed SDK.
- [Hvigor command-line reference](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ide-hvigor-commandline) is the reference for build arguments. Installed tool help and the repository's configuration determine the command for this project.
