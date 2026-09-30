# Headless Build Setup

Use this reference to prepare the user's SSH build host or diagnose toolchain and signing failures.

## Select and install the toolchain

1. Inspect the host OS/architecture and the target project's SDK/API requirements, lockfiles, build scripts, and existing toolchain. For a new project, choose a supported SDK and template suitable for the user's app and phone.
2. Reuse a compatible installation. Otherwise obtain Huawei's official Command Line Tools for that host and SDK release, using the user's chosen tools directory outside the project. Check available official checksums before extracting. AgentGo's ability to run on a host does not establish that Huawei supports that host as a build platform.
3. Inspect the distribution's contents and help. Install missing project-required SDK components and compatible Java/Node prerequisites using that release's documented setup. Include native build tools only when the target app or its dependencies require them.
4. Configure `PATH`, `JAVA_HOME`, and any SDK paths required by the selected toolchain or the user's build scripts. Source a trusted environment file explicitly if needed: noninteractive SSH sessions may not load the interactive shell profile. Do not assume custom variables from another repository are recognized.
5. Verify the selected SDK, Hvigor, ohpm, HDC, and required language runtimes. Run the project's dependency installation and build check; downloading an archive alone does not establish a working environment.

Resolve versions from the target project and official toolchain requirements. Do not prescribe AgentGo's SDK, JDK, Node versions, or bundled remote runtime as the user's build environment. If the required tools are unavailable for the host, explain the mismatch and choose a supported machine with the user.

## Build the user's app

Prefer the project's existing build wrapper, including any asset or native dependency preparation. If it has no wrapper, use the installed Hvigor CLI according to its help. Use lockfile-compatible dependency commands, including `ohpm install --all` when appropriate.

For a project containing `hvigorw`, the following is a command shape. Set `BUILD_PRODUCT`, `BUILD_MODULE`, and `BUILD_TARGET` from the project's actual product and module definitions first:

```sh
./hvigorw --mode module \
  -p "product=$BUILD_PRODUCT" \
  -p "module=$BUILD_MODULE@$BUILD_TARGET" \
  -p buildMode=debug assembleHap --no-daemon
```

Do not create or select a product named `dev` merely because the requested build is for testing. Resolve the artifact path from the actual build output. Keep logs in a temporary or ignored directory, and distinguish compilation success from a complete package containing all runtime assets.

## Debug signing

Use signing materials belonging to the user's target app. A debug install needs a compatible certificate/key and a provisioning profile for its bundle and the intended device. Reuse valid existing configuration; a profile for a different app is not interchangeable.

Configure the chosen product's `signingConfig` through the toolchain's supported signing workflow. Keep keystores, profiles, password material, and local signing paths outside tracked files, with private permissions. When transferring an existing DevEco encrypted-password setup, its companion `material` files may also be required; copying only the keystore can be insufficient. Use an authorized secure transfer rather than asking for secrets in chat.

For a missing AppGallery Connect registration or profile, state the selected app identity, device enrollment, and exact missing configuration. Let the user complete required account or agreement steps. Do not register a different app or uninstall an existing one as a signing workaround.

Inspect the HAP's embedded identity and the signing result before deployment. An unsigned HAP can demonstrate a successful build but is not ready for device installation.

## Official references

- [Huawei Command Line Tools](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides-V5/ide-commandline-get-V5): select the documentation version matching the intended SDK.
- [Hvigor command-line reference](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ide-hvigor-commandline): use the installed CLI help and the target project's configuration to resolve current commands.
