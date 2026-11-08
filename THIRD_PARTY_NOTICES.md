# Third-party components

The application packages the following components. Their license texts are included in entry/src/main/resources/rawfile/licenses/ and therefore in the HAP.

- OpenSSL 3.5.8 — Apache-2.0; [upstream release](https://github.com/openssl/openssl/releases/tag/openssl-3.5.8), license OpenSSL.txt. Copyright The OpenSSL Project Authors.
- libssh2 — BSD-3-Clause, pinned upstream commit 8e181e7a8e2ded832be63d2e0749d8ff8dc26cd6; [source](https://github.com/libssh2/libssh2/tree/8e181e7a8e2ded832be63d2e0749d8ff8dc26cd6), license libssh2.txt. This is a pinned source snapshot, not a claim of a newer numbered release.
- xterm.js, @xterm/addon-fit, @xterm/addon-web-links and @xterm/addon-unicode11 — MIT; exact versions are pinned in packages/web-terminal/package-lock.json; licenses xterm.txt, addon-fit.txt, addon-web-links.txt and addon-unicode11.txt. Copyright The xterm.js authors.
- Chat Markdown uses markdown-it 15.0.2 (MIT) and highlight.js 11.12.0 (BSD-3-Clause), bundled offline for native rendering. Exact transitive versions are pinned in `packages/chat-markdown/package-lock.json`; their license texts are included in `chat-markdown.txt`. `packages/chat-markdown/build.mjs` regenerates both the parser bundle and the notices.

Native archive SHA-256 checksums and cross-compilation options are fixed in scripts/prepare-ssh-deps.mjs. Upstream source is unmodified; build settings disable shared libraries, optional examples/tests and zlib compression.

The optional local integration test uses AsyncSSH (EPL-2.0) with cryptography and bcrypt in an ignored Python virtual environment. These testing dependencies are not distributed in the app.

## Conversation design reference

The native conversation presentation references the turn/process/final-answer organization in [agegr/pi-web](https://github.com/agegr/pi-web/tree/135517b26c9f74a1a796569c3c8d2a9cf65b3b43) (MIT). The ArkUI components, event projection and persistence adapters are implemented in this project; the upstream React/Next.js application is not bundled.

## Terminal fonts

Nerd Fonts v3.5.1 Mono Regular/Bold editions of JetBrains Mono, Fira Code and Hack are bundled unmodified. Original download URLs, release archive digests and individual TTF hashes are recorded in `packages/web-terminal/public/fonts/manifest.json`; Vite copies the directory to `entry/src/main/resources/rawfile/terminal/fonts/` in the HAP.

- JetBrains Mono — JetBrains copyright, SIL OFL 1.1; `JetBrainsMono-LICENSE.txt`.
- Fira Code — its upstream copyright holders, SIL OFL 1.1; `FiraCode-LICENSE.txt`.
- Hack — Source Foundry MIT, DejaVu public-domain notice and Bitstream Vera; `Hack-LICENSE.txt`.
- Nerd Fonts — Ryan L McIntyre and contributors; top-level notice in `NerdFonts-LICENSE.txt`. Each family README preserves the release icon-set authors, source URLs, versions and license table; the `licenses/` directory retains the glyph source notices supplied in the same upstream tag. See `NerdFonts-license-audit.md` for the upstream component breakdown, including unresolved upstream labels.

[Official font release](https://github.com/ryanoasis/nerd-fonts/releases/tag/v3.5.1).

- Provider brand icons — @lobehub/icons-static-svg 1.95.0 (MIT), copyright (c) 2023 LobeHub; [source](https://github.com/lobehub/lobe-icons). License: rawfile/licenses/lobehub-icons.txt. Brand marks remain the property of their respective owners.
- Ant Ling and Radius brand marks identify their services. Sources: [Ant Ling](https://mdn.alipayobjects.com/huamei_yj1ans/afts/img/g8JZRrqn3R8AAAAAQCAAAAgADqLdAQFr/original), [Radius](https://radius.earendil.com/assets/radius/favicon.svg). SVG dimensions and monochrome rendering were normalized for native display.

## Mobile global Agent

Global conversations bundle `@earendil-works/pi-ai`, `@earendil-works/pi-durable`, `@earendil-works/pi-codemode`, `@earendil-works/pi-mcp` and `@earendil-works/chord` 1.5.0 (MIT), with provider SDKs and transitive dependencies pinned in `packages/mobile-agent/package-lock.json`. `packages/mobile-agent/build.mjs` collects license texts for all bundled packages into `rawfile/mobile-agent/THIRD_PARTY_LICENSES.txt` inside the HAP. The app supplies native networking, credential storage, the internal MCP tool executor, a HarmonyOS SQLite adapter and ArkUI presentation; the Node.js coding-agent runtime is not embedded for phone execution.

## Remote project Agent

Remote runtime archives include `@earendil-works/pi-ai` and `@earendil-works/pi-coding-agent` 1.5.0 (MIT), with exact transitive versions recorded in `packages/remote/package-lock.json`. The archives preserve the upstream packages and their license files; packaging removes only reviewed binaries for other platforms. AgentGo supplies the SSH protocol service, isolated SDK configuration and phone credential broker. These Node.js packages are downloaded to the SSH host, not embedded for execution on the phone.

## Optional network proxy

Mihomo v1.19.31 (MetaCubeX and contributors) is distributed under GPL-3.0. Its complete upstream license is bundled as `rawfile/licenses/mihomo.txt` and `bin/MIHOMO_LICENSE` in remote runtimes. [Corresponding upstream source](https://github.com/MetaCubeX/mihomo/tree/v1.19.31). Remote release archives are SHA-256 pinned in `scripts/prepare-mihomo-runtime.mjs`; the native source integration and build instructions are kept with the native bridge.

The optional Pi package is organized under `plugins/packages/network-proxy`. Its JavaScript dependency versions and integrity values are fixed in that package's lockfile; undici (MIT) and yaml (ISC) retain their upstream LICENSE files in the bundled runtime.

The remote `bin/agentgo-subscription` helper also links the pinned Mihomo URI converter; its wrapper source is in `plugins/packages/network-proxy/native/` and is built by `scripts/prepare-subscription-parser.mjs` during runtime packaging. It shares `bin/MIHOMO_LICENSE`.

The phone runtime embeds Mihomo outbound adapters in `libagentgo_mihomo.so`; the app-owned HTTP/CONNECT listener exposes only an authenticated loopback endpoint. Exact source archives and SHA-256 values are recorded in `scripts/mihomo-native-lock.json`. Build with `node scripts/prepare-mihomo-native.mjs`. The isolated [Go toolchain fork](https://github.com/jgowdy/go/tree/1a087d05b5cf9573876b18812d8d5516f16bbe57) adds ARM64 general-dynamic TLS required by the OHOS musl loader. Go is BSD-3-Clause; its full license is bundled in `rawfile/licenses/go-native-proxy.txt`. No third-party application UI or VPN service code is included.

## Curated third-party web plugins

The optional Web Access MCP CLI is `pi-web-access` 0.36.0, MIT, copyright (c) 2025
Nico Bailon; [upstream](https://github.com/nicobailon/pi-web-access).
The optional Browser Use MCP server is `browser-use` 0.13.10, MIT, copyright (c)
2024 Gregor Zunic; [upstream](https://github.com/browser-use/browser-use).
Full notices are retained in `plugins/licenses/` and curated publication assets.
The npm and Python dependency versions and hashes are recorded in their package
lock and `uv.lock`; downloaded packages preserve their upstream license files.
These optional engines execute on the selected SSH host, outside the HAP.

Browser installation downloads official uv 0.12.23 (MIT or Apache-2.0), managed
Python 3.12, and Google Chrome for Testing 154.0.8037.92 from pinned official
locations. `plugins/browser-assets.json` records archive hashes and platform
paths. These archives are fetched separately on demand and retain their upstream
notices. AgentGo's thin launcher sets profile/process options without changing the
upstream browser automation implementation.

## Plugin icons

Plugin marks use the unmodified `globe-simple`, `text-aa` and `puzzle-piece` duotone SVGs from [Phosphor Icons](https://github.com/phosphor-icons/core/tree/2b75f3ad12b420c9504ef05df8d2564a28f8500e), pinned to commit `2b75f3ad12b420c9504ef05df8d2564a28f8500e`. They are bundled as `plugin_network_proxy.svg`, `plugin_session_naming.svg` and `plugin_generic.svg`; ArkUI applies the App accent color while preserving the original geometry and duotone opacity. MIT license, copyright (c) 2023 Phosphor Icons; full notice: `rawfile/licenses/phosphor-icons.txt` inside the HAP.

## Local Linux sandbox

The headless Linux integration follows the architecture of [HiSH](https://github.com/harmoninux/HiSH/tree/db2b51b90a06922619ab356c86874554724633bd) (MIT; harmoninux contributors). AgentGo supplies its own ArkUI, command service, durable receipts and native worker bridge. The upstream UI is not bundled. The HiSH notice is retained in `rawfile/licenses/linux/hish.txt`.

The HAP contains the **TCI-only** ARM64 build of [harmoninux/QEMU](https://github.com/harmoninux/qemu/tree/50ce7096eb6b338bee88a0960c543f93f1b16959), based on QEMU (Fabrice Bellard and contributors), GPL-2.0 with compatible per-file licenses. There is no JIT build or firmware bundle. Complete pinned source archive URLs, SHA-256 digests and reproducible build options are in `scripts/linux-native-lock.json` and `scripts/prepare-linux-native.mjs`; no additional upstream source patches are applied. Original license texts are bundled under `rawfile/licenses/linux/`.

Linked dependencies: GLib 2.82.0 (LGPL-2.1-or-later), PCRE2 10.45 (BSD-3-Clause), libffi 3.4.6 (MIT), libslirp revision `26be815b86e8d49add8c9a8b320239b9594ff03d` (BSD and compatible notices), libfdt revision `b6910bec11614980a21e46fbccc35934b671bd81` (BSD-2-Clause), and keycodemapdb revision `f5772a62ec52591ff6870b7e8ef32482371f22c6` (BSD/GPL-2.0). Subproject revisions are fixed in the pinned QEMU Meson wraps. Source archives, intermediate objects and link commands remain in the ignored `.native-deps/linux/` build tree for rebuilding/relinking.

The Linux kernel and Alpine filesystem are fetched separately from [harmoninux/linux-config](https://github.com/harmoninux/linux-config), releases `kernel-20260228` and `rootfs-20260117`, with exact hashes in `rawfile/linux-runtime.json`. Linux is GPL-2.0; Alpine packages retain their individual licenses and corresponding sources are available from the upstream Alpine package repositories. Git, Python, Node and other user-selected packages are installed inside the guest and are not part of the HAP. Distribution of native binaries must preserve the associated licenses and corresponding source/build material.
