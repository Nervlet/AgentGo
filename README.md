<h1 align="center">
  <img src="AppScope/resources/base/media/nervlet_icon.png" width="64" alt="" valign="middle" /> AgentGo
</h1>

<p align="center"><strong>HarmonyOS 上的 SSH 与 Coding Agent 工作台</strong></p>
<p align="center">连接自己的机器，使用自己的模型服务。在一个原生应用里运行 Agent、看改动、用终端。</p>
<p align="center">
  <a href="#安装">安装</a> · <a href="#快速开始">快速开始</a> · <a href="#从源码构建">从源码构建</a> · <a href="CHANGELOG.md">更新日志</a>
</p>

> AgentGo 仍处于预发布阶段。本文描述 `main` 上的功能，已发布的安装包可能不包含最新改动。

## 功能

| 能力 | 可以做什么 |
| --- | --- |
| **SSH 项目会话** | 在自己的 macOS 或 Linux 主机运行 Pi。断开 App 不会停止远端任务，重新连接可继续查看进度。 |
| **本机助手** | 在 HarmonyOS 设备上运行轻量 Pi，使用本机 `/workspace` 和原生文件工具；不需要 SSH 主机即可发起会话。 |
| **文件、Git 与终端** | 在项目会话里看每轮 Diff、编辑和传输文件、查看 Git 状态、打开终端或管理端口转发。支持将文件和图片附到消息中。 |
| **Agent 工作流** | 使用 Skills 和快捷命令，展开工具执行过程、压缩上下文、编辑重试或续跑。远端会话可从已保存的用户消息创建分支，不中断原任务。 |
| **工具集成** | 用 Codemode 调用 App 和 MCP 工具。按需启用网页访问、浏览器操作和网络加速；浏览器支持独立会话、截图和授权文件上传。 |
| **多设备配置** | 可选云同步 SSH、模型、项目和远端会话入口。聊天记录仍在各自的执行端，配置同步不会启动远端任务。 |

AgentGo 内置 [Pi](https://pi.dev/)，本机与远端会话共享模型服务设置。使用「设置 → 模型服务」添加自己的 API Key。应用市场正式构建不提供 ChatGPT 账号登录（OpenAI Codex）；Dev 调试包保留该服务。集成的安装和限制见[内置功能包](plugins/README.md)。

## 安装

| 渠道 | 适合谁 |
| --- | --- |
| **华为应用市场** | 上架后搜索「AgentGo」。正式版采用付费下载、一次买断；可用版本、支持设备和价格以市场显示为准。没有 App 内订阅或会员门槛。 |
| **[GitHub Releases](https://github.com/Nervlet/AgentGo/releases)** | 有仓库访问权限的用户可查看已发布构建。[Dev 预发布](https://github.com/Nervlet/AgentGo/releases/tag/prerelease)使用独立包名 `com.nervlet.agentgo.dev`，真机侧载需匹配设备的调试签名。 |

- **设备**：HarmonyOS API 12+、arm64；本机助手需要 API 14+。鸿蒙电脑（API 26.0.1+）可在本机 `/workspace` 运行 Shell 命令。界面支持窄屏、折叠屏和宽窗口。
- **SSH Host**：macOS ARM64 或 Linux x64 / ARM64（glibc）。首次安装运行包的系统要求见[远端运行时](packages/remote/README.md#runtime-and-installation)。本机助手不需要 SSH 主机。
- **费用**：模型服务账号、API 用量及远程主机由用户自行选择并承担费用。

## 快速开始

1. **选模型**：打开「设置 → 模型服务」，添加模型服务并选择模型。发送 AI 请求需要华为账号授权；未登录仍可使用 SSH、查看历史和停止已接受的任务。
2. **选执行位置**：新建会话时选择「本机」，或在「设置 → SSH 连接」添加主机，再从会话的项目菜单选择远程目录。首次连接和主机指纹发生变化时需确认指纹。
3. **开始工作**：在聊天页发送任务。需要看代码或命令时，从宽窗口会话头部的「更多」打开文件、改动、Git、端口或终端；手机使用工具标签栏。

在鸿蒙电脑的「设置 → 本机开发环境」可添加 **HiShell** 或**融合开发引擎**。请先在对应环境启动 SSH 服务；AgentGo 只连接本机回环端口，不安装或启动该服务。HiShell 默认用 `ohos`、端口 `8022` 和 SSH 密钥，可从会话侧栏直接打开终端；不支持 Agent 会话。融合开发引擎填写已转发的端口和 Linux 用户名，兼容的 Linux 环境可像普通 SSH 主机一样绑定项目。

<details>
<summary>键盘快捷键与缩放</summary>

| 快捷键 | 动作 |
| --- | --- |
| `Ctrl + Enter` | 发送消息；普通 Enter 换行 |
| `Ctrl + N` / `Ctrl + Shift + N` | 新建当前环境会话 / 新建全局会话 |
| `Ctrl + K` | 搜索机器、项目和会话；方向键选择，Enter 打开 |
| `Ctrl + Shift + B` / `Ctrl + Shift + E` | 展开或收起左侧栏 / 文件栏 |
| `` Ctrl + ` `` | 聚焦 SSH 终端；已聚焦时返回聊天 |
| `Ctrl + ,` | 打开设置 |
| `Esc` | 关闭当前菜单、临时面板或返回设置；不停止 Agent |
| `Ctrl + =` / `Ctrl + +` / `Ctrl + -` / `Ctrl + 0` | 放大、缩小或恢复默认缩放 |

快捷键跟随焦点；终端与文件编辑器保留自身的 `Ctrl + N`、`Ctrl + K` 和 `Esc`。界面缩放每档 5%，范围为 80%–140%，自动保存。会话与设置界面支持双指缩放，终端的双指手势调整终端字体。宽窗口工具区可通过工具页头部进入或退出软件内全屏。

</details>

## 安全与隐私

- **主机与凭据**：密钥和模型凭据经系统 HUKS 保护。远端工具以所选 SSH 用户的权限直接执行，不经 App 逐条审批；请仅连接信任的主机。MCP 内部传输不对外监听，令牌和环境变量不进入工具结果。
- **登录**：账号状态与退出入口位于「设置 → 华为账号」。临时网络故障不会清除仍有效的授权；凭据到期后才阻止新 AI 请求。发送时会尝试静默恢复，需重新授权时保留草稿，手动登录后不会自动发送。退出不会退出系统账号、清除历史或停止远端任务。
- **反馈**：错误反馈需逐次确认，不读取聊天正文、命令输出或设备唯一标识。
- **限制**：暂不提供私钥明文导出、SSH Agent 转发、跳板机或本机助手历史的跨设备同步。

<details>
<summary>云同步范围与条件</summary>

「设置 → 云同步」默认关闭。需要中国大陆地区的 HarmonyOS 6.1+、云空间 6.3+，使用同一华为账号及相同应用和签名环境，并在系统云空间开启应用同步。旧系统仍可使用本地功能。开启后在保存、首次加载、回到前台及系统通知触发时同步，不依赖后台持续运行。

- 同步 SSH、模型配置、新会话默认偏好、项目、排序和远端会话入口。OAuth 登录、主机指纹信任、本机会话、草稿、工具窗口、运行进程和当前代理状态不同步。正在使用的配置和带未处理草稿的会话会延后应用。
- 「本机开发环境」中的 HiShell 和融合开发引擎连接，仅保存在配置它们的设备上；关联项目、会话入口、排序和从该连接引导创建的专用凭据也不同步。普通 SSH 连接即使使用回环地址，仍按普通连接处理。
- 凭据及网络订阅需另行开启同步，首次开启需验证身份；查看、导出和管理凭据仍需单独解锁。订阅链接由各端自行下载，手动配置文本加密同步。切换到不匹配的系统账号会停止上传。关闭 App 内同步不会删除云端历史版本。
- 默认模型、推理强度和 Fast 偏好随配置同步。未设默认时，只有一个服务就使用该服务的默认模型；有多个服务时需要选择。已运行的远端轮次仍使用启动时的选择。远端网络加速按 SSH 用户与 Dev/正式环境共享，修改需要匹配主机的当前版本，不会自动覆盖新配置。
- 云同步使用带父版本的记录保留修改和删除标记，冲突由用户选择。网络或云空间异常时保留本地数据，可稍后重试。

</details>

## 文档与反馈

- [更新日志](CHANGELOG.md) · [问题与建议](https://github.com/Nervlet/AgentGo/issues)（需要仓库权限）
- [远端运行时](packages/remote/README.md) · [JSONL 协议](packages/remote/protocol.md) · [内置功能包](plugins/README.md)
- [开发约定](AGENTS.md) · [测试说明](tests/README.md) · [SSH 测试](tests/ssh/README.md) · [第三方许可](THIRD_PARTY_NOTICES.md)

## 从源码构建

构建环境：macOS、DevEco Studio 或 Command Line Tools（API 26.0.1 或更高）、Node.js 22.21+、npm 11+、JDK 21、Go 1.26+，以及 `make`、`perl`、`clang`、`cmake`、`ninja`、Python 3。

```sh
git clone git@github.com:Nervlet/AgentGo.git
cd AgentGo
cp build-profile.example.json5 build-profile.json5
ohpm install --all
npm ci --prefix packages/mobile-agent
node scripts/prepare-agent-runtime.mjs
node scripts/build-hap.mjs
```

默认构建 `default` 产品的 debug HAP；没有签名配置时产物为 unsigned HAP。侧载前配置设备授权和签名，Dev 构建用 `node scripts/build-hap.mjs --product dev`。`prepare-agent-runtime.mjs` 生成随 HAP 打包的远端 Runtime；首次连接按需上传，更新时等待任务空闲再切换，不降级、不重放任务。同一 SSH 用户和同一环境的设备共享远端服务；纯界面改动复用现有运行包。详见[安装与更新机制](packages/remote/README.md#runtime-and-installation)。

### 真机部署与检查

```sh
# 首次准备官方 DevEco CLI（也可通过 DEVECO_CLI 指定已有入口）
npm install --prefix ~/Library/Caches/AgentGo/tools/deveco-cli/1.3.0-stable \
  --ignore-scripts --no-audit --no-fund @deveco/deveco-cli@1.3.0-stable

# 将示例地址换成 hdc list targets 中的设备地址或序列号
HDC_TARGET=127.0.0.1:13379
node scripts/deploy-dev.mjs --target "$HDC_TARGET"
node scripts/deploy-dev.mjs --target "$HDC_TARGET" --full
node scripts/deploy-dev.mjs --target "$HDC_TARGET" --stop
```

首次部署建立完整基线；兼容的 UI 改动使用签名 HQF 热重载，资源、原生库或 Runtime 变更走完整构建。`--full` 用于冷启动和覆盖安装检查，`--stop` 结束监听。脚本读取 `build-profile.json5` 或 `.signing/build-profile.json5` 中的 Dev 签名，不改正式产品配置。CI 和正式版使用完整构建流程。参见华为[热重载](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-hot-reload/)及 [CLI 命令](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-deveco-cli-options/)。

```sh
# 首次测试依赖见 tests/README.md
node scripts/test.mjs
node scripts/check-localization.mjs
node scripts/check-design-tokens.mjs
node scripts/check-line-length.mjs
```

开发前阅读 [AGENTS.md](AGENTS.md)。模型提示词和工具说明使用英文，界面文案写入 `entry/src/main/resources/{base,en_US,zh_CN}`。逻辑测试不能替代真机上的宽窄窗口、折叠、主题、键盘和草稿验证。

<details>
<summary>仓库地图</summary>

| 目录 | 职责 |
| --- | --- |
| `entry/` | HarmonyOS 原生 App（ArkTS / ArkUI），使用 SSH / SFTP / PTY 连接项目主机 |
| `packages/mobile-agent/` | 本机 Pi、Codemode 与原生工具桥接 |
| `packages/remote/` | 远端 Pi Runtime、Skills 与 JSONL 协议 |
| `packages/application/` | App 和 Pi 共用的能力契约 |
| `plugins/` | 随 Runtime 打包的网络加速、网页访问、浏览器操作等集成 |
| `scripts/` · `tests/` | 构建、发布、校验及回归测试 |

</details>

<details>
<summary>华为账号与云空间接入配置</summary>

**账号授权**：Account Kit 只获取 `openid` / `idtoken`，不获取完整账号资料，不使用 Client Secret，也不需要自建账号服务器。ID Token 仅在本机内存中验签和校验应用 Client ID、有效期及 nonce，不进入 SSH、模型请求或诊断日志。稳定版与 Dev 分别核对 AGC 账号服务、签名指纹和 Client ID。非默认 Client ID 配置在 entry 模块的 `metadata.client_id`，不能填项目 Client ID 或 Client Secret。参见[接入指导](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/account-client-id)和 [ID Token 验证](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/account-faq-12)。

**云空间**：按[华为接入指导](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/data-sync-with-cloud/)启用 ArkData 端云结构化数据同步。创建容器 `agentgo_sync`（`agentgo_sync.db`），创建数据类型 `SyncRevision` 和 `SyncSecretRevision`，各含 `id`（String）及 `envelope`（**Encrypted String**）。凭据与网络订阅只进入后者；本机数据库加密，收到的凭据重新存入 HUKS。debug 接开发环境，release 接生产环境，正式版与 Dev 各自隔离。生产环境字段只能增加，发布前请核对配置。编译或本地模拟通过不代表云侧已开通。

</details>

## 发布

[HarmonyOS release](.github/workflows/harmony-release.yml) 启用时，`main` 更新 Dev 预发布，`vX.Y.Z` 标签构建正式发布包。打标签前同步 [AppScope/app.json5](AppScope/app.json5) 和 [CHANGELOG.md](CHANGELOG.md) 的发布版本。应用市场送审和上架另行完成；付费下载、购买权益和加密分发以应用市场分发流程验证，不用侧载或 IAP 沙箱替代。Runtime 单独使用数字版本号，同一版本及平台的归档不可变。
