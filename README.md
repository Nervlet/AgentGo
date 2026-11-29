<p align="center">
  <img src="AppScope/resources/base/media/nervlet_icon.png" width="96" alt="AgentGo">
</p>

# AgentGo

面向 HarmonyOS 手机与折叠屏的 SSH 与 Coding Agent 工作台。

AgentGo 把远程开发、终端和 Agent 会话放进一个原生 HarmonyOS 应用。项目会话通过 SSH 在远程主机运行 Pi；全局会话在手机运行轻量 Pi，使用手机工作区和原生文件工具。两者共享模型服务、工具契约和应用能力。

> **状态**：pre-release。接口、存储格式和发布流程仍可能变化。

## 功能

- **项目会话**：连接 SSH 主机，在远端项目中运行 Pi；支持流式回复、工具过程、文件 Diff、Git、文件编辑、下载和端口转发。
- **全局助手**：在手机运行 Pi 轻量核心，使用共享 `/workspace` 和原生文件工具；通过 Codemode 调用 App 工具和 MCP 工具。
- **工作区**：文件浏览、预览、编辑、导入导出、附件和图片输入；SSH 项目支持文件、Diff、Git 和终端，手机工作区支持原生文件管理。
- **Agent 工作流**：Skills 与快捷命令、会话分叉、上下文压缩、编辑重试、失败后继续，以及可展开的工具执行过程。
- **集成**：API Key / OpenAI Codex（ChatGPT 账号登录）、MCP、网页访问 / 浏览器操作等工具、网络加速。
- **安全**：凭据经 HUKS 加密保存；主机指纹需要确认；错误反馈仅在用户确认后发送。

## 收费方式

正式版采用应用市场付费下载、一次买断，计划售价人民币 10 元（以市场后台实际配置为准）。App 内不提供订阅、试用计时或会员功能门槛。模型服务账号、API 用量及远程主机费用由用户自行承担。

`dev` 产品使用独立的包名与华为应用 ID，可侧载测试完整功能；付费下载、购买权益和加密分发须使用正式应用的市场分发流程验证，不能用 IAP 订阅沙箱或侧载运行结果替代。

## 架构

```text
HarmonyOS App (ArkTS / ArkUI)
├── 项目会话 ── SSH / SFTP / PTY ── 远程主机 + Pi
├── 全局会话 ── mobile-agent (phone Pi) ── /workspace + native file tools
└── 共享应用服务 / MCP / 内置功能
```

| 目录 | 职责 |
| --- | --- |
| `entry/` | HarmonyOS 原生 App |
| `packages/mobile-agent/` | 手机 Pi 与 Codemode |
| `packages/remote/` | 远端 Pi 运行时、Skills 与协议 |
| `packages/application/` | App / Pi 共用工具契约 |
| `plugins/` | 内置功能（网络加速、网页访问、浏览器操作等）的远端包 |
| `scripts/` | 构建、同步、发布和测试脚本 |
| `tests/` | 客户端与跨模块回归测试 |

## 环境要求

- **构建**：macOS；DevEco Studio 或 Command Line Tools（API 26）；Node.js 22.21+；npm 11+；JDK 21；Go 1.26+；`make`、`perl`、`clang`、`cmake`、`ninja`、Python 3。
- **设备**：HarmonyOS API 12+，arm64；全局助手需要 API 14+。
- **远端运行时**：macOS ARM64 或 Linux x64 / ARM64（aarch64，glibc）。

## 快速开始

```sh
git clone git@github.com:Nervlet/AgentGo.git
cd AgentGo

cp build-profile.example.json5 build-profile.json5
ohpm install --all

npm ci --prefix packages/mobile-agent
node scripts/prepare-agent-runtime.mjs
node scripts/build-hap.mjs
```

`prepare-agent-runtime.mjs` 生成远端 Agent 运行包，`build-hap.mjs` 会把它们打入 HAP，连接时按需经 SSH 上传；后台 Runtime 确有更新时独立准备，兼容会话可继续查看和停止任务，空闲后自动切换，无需确认。仅更新 App 界面不会重新上传 Runtime。`build-hap.mjs` 默认构建 unsigned HAP。真机安装前需要在 `build-profile.json5` 配置签名；发布流程见 `.github/workflows/harmony-release.yml`：推送 `main` 更新 Dev 预发布；推送 `vX.Y.Z` 标签发布正式版，发布说明取自 [CHANGELOG.md](CHANGELOG.md) 对应版本。

## 使用方式

| 场景 | 起点 | 执行位置 |
| --- | --- | --- |
| 全局助手 | 设置 → 模型服务；新建会话时选择本机 | 当前设备 |
| 项目开发 | 设置 → SSH 连接；在会话上方的 Project 菜单选择远程目录 | SSH 主机 |
| 终端、Git 与端口转发 | 远程项目会话右侧工具区 | SSH 主机 |

电脑端在会话头部的更多菜单切换文件、改动、Git、端口和终端；工具页头部单独提供软件内全屏、退出全屏及关闭按钮。手机端保留工具标签栏。

界面缩放支持 `Ctrl+=` / `Ctrl++` 放大、`Ctrl+-` 缩小和 `Ctrl+0` 恢复 100%，兼容小键盘。每档 5%，范围为 80%–140%，自动保存。会话与设置界面也支持双指缩放；终端内双指手势调整终端字体。

键盘快捷键按当前焦点响应：

| 快捷键 | 动作 |
| --- | --- |
| Ctrl + Enter | 在聊天输入框发送；普通 Enter 继续换行 |
| Ctrl + N / Ctrl + Shift + N | 当前环境新会话 / 新全局会话 |
| Ctrl + K | 搜索机器、项目和会话；上下键选择，Enter 打开，Esc 关闭 |
| Ctrl + Shift + B | 展开或收起左侧栏 |
| Ctrl + Shift + E | 打开文件栏 |
| Ctrl + 反引号 | 打开当前 SSH 终端；终端已聚焦时返回聊天 |
| Ctrl + 逗号 | 打开设置 |
| Esc | 关闭当前菜单、临时面板或返回设置；不停止 Agent |

终端与文件编辑器聚焦时，Ctrl + N、Ctrl + K 和 Esc 保留给其原有操作。独立连接页和未完成的创建表单不接管导航快捷键。

## 开发与测试

### Dev 真机部署

日常真机迭代默认使用下列入口，明确指定 HDC 设备。首次建立完整调试基线；监听存活、应用未重启且仅修改已有 UI 组件实现时，后续自动构建签名 HQF 并热重载。资源、原生库、运行包、导入/组件结构、新增或删除文件等变化，以及外部重装、应用重启或补丁失败，会回退全量部署。

```sh
# 首次安装官方 CLI；也可通过 DEVECO_CLI 指定已有 CLI 的入口文件
npm install --prefix ~/Library/Caches/AgentGo/tools/deveco-cli/1.3.0-stable \
  --ignore-scripts --no-audit --no-fund @deveco/deveco-cli@1.3.0-stable
node scripts/deploy-dev.mjs --target <HDC设备地址或序列号>
node scripts/deploy-dev.mjs --target <同一设备> --full  # 强制重建基线
node scripts/deploy-dev.mjs --target <同一设备> --stop  # 结束本设备监听
```

需要可用的 API 26 工具链、JDK 和已授权该设备的 Dev 调试签名。脚本优先读取本地 `build-profile.json5` 的 Dev 签名，未配置时读取 `.signing/build-profile.json5` 中名为 `dev` 的配置。签名、构建副本、基线和日志仅保存在本机缓存，按仓库和设备隔离；不会改变工作区的正式包配置。每次输出实际补丁字节数和总耗时，源码未变化时不部署。热重载会重新执行部分入口逻辑，不能保证所有临时界面状态都保留；需要验证冷启动时使用 `--full`。手机/折叠屏仍需按开发约定完成实机验证。

此入口用于本地 Dev 迭代；CI、正式版构建和完整 HAP 安装验证继续使用原有流程。详见华为[热重载](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-hot-reload/)和 [CLI 命令](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-deveco-cli-options/)说明。

### 华为账号授权登录

首次进入先显示独立登录页，登录后继续原有模型与开发环境配置引导；再次启动先静默恢复，成功后直接回到工作台。使用中登录失效不会强制跳页；发送消息时先等待静默恢复，成功后继续发送未变更的草稿，网络错误会保留草稿并在输入区提示。需要重新授权时打开可返回的登录页，手动登录成功后不会自动发送。账号状态与退出入口位于「设置 → 华为账号」，登录页提供「登录与隐私」说明。

后台校验不提前清空仍有效的登录，临时网络故障也不视为主动退出；凭据真正到期后仍会阻止新 AI 请求。返回用户在离线恢复失败时可以查看本机内容，但没有有效凭据就不能生成 AI 内容。

使用 Account Kit 的 `openid` / `idtoken`，不获取完整手机号、身份证、头像或昵称，不使用 Client Secret，也不需要自建账号服务器。ID Token 仅在本机内存中使用，通过华为固定公钥地址校验 RSA-SHA256 签名、应用 Client ID、签发方、有效期及随机 nonce，并与 SDK 返回的用户标识核对。令牌、用户标识不进入 SSH、模型请求、云同步或诊断日志；本机仅持久化是否允许 SDK 静默恢复登录。

退出的是 AgentGo 应用登录，不会退出系统华为账号、删除模型凭据或清空历史；未登录仍可使用 SSH、查看历史、取消队列和停止已接受的任务。账号授权登录不等同于独立实名认证结果，最终审核认可范围需与审核方确认。

开发前需确认正式版与 Dev 各自在 AGC 的账号服务、签名指纹与 Client ID 配置。Client ID 与 APP ID 相同可使用现有 `app-identity.json` 的 APP ID；不同时，按[官方指导](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/account-client-id)在 entry 模块 `metadata.client_id` 中配置对应应用的公开 Client ID，不能填写项目 Client ID 或 Client Secret。验证参考[官方客户端 ID Token 验证说明](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/account-faq-12)。

### 云空间配置同步

设置 → 云同步，接入 ArkData 端云结构化数据同步。默认关闭；凭据和网络订阅另行选择，首次开启时验证身份，授权后在 App 前台自动加密同步；关闭此选项即停止敏感配置同步，再次开启需重新验证。查看、导出和管理凭据仍需单独解锁。需要中国大陆地区的 HarmonyOS 6.1+、云空间 6.3+，同一华为账号、同一应用及对应签名环境，并在系统云空间中开启应用同步。旧系统仍可使用本地功能。

云侧按[华为接入指导](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/data-sync-with-cloud/)配置：启用应用的云空间能力，创建容器 `agentgo_sync`（对应 `agentgo_sync.db`），创建数据类型 `SyncRevision` 和 `SyncSecretRevision`，各自添加 `id`（String，端侧去重主键）和 `envelope`（**Encrypted String**）。`envelope` 包含配置及选择同步的敏感数据，不能改成普通 String。凭据与订阅只进入 `SyncSecretRevision`，关闭凭据同步时不上传或下载该表。先在开发环境配置并验证；debug 签名连接开发环境，release 签名连接生产环境，正式版和 Dev 包名各自隔离。生产环境字段部署后只能增加，发布前必须核对配置。

配置保存后、首次加载或回到前台时尝试同步，并监听系统同步触发通知；不依赖后台持续运行。

本地同步数据库启用加密，凭据接收后重新存入本机 HUKS 保险库。同步使用带父版本的不可变记录，避免系统按修改时间解冲突时丢失双方修改；删除也保留版本标记。发生冲突由用户选择版本，云空间不足或网络故障时保留本地数据，恢复后可重试。系统账号与本地绑定的同步账号不一致时停止上传，避免将原账号配置发送到另一账号。

模型选择器中的“设为新会话默认”保存模型、推理强度和 Fast 偏好。未设默认且只有一个服务时使用该服务的默认模型；有多个服务时先选择，不按服务列表顺序猜测。远程会话以主机保存的模型选择为准，正在运行的轮次保留启动时的模型；另一设备修改后，旧选择不会覆盖新版本。OAuth 偏好只含公开模型信息和账号指纹，登录令牌及机器授权仍由各设备独立持有。

远端网络加速由对应 SSH 用户及正式版 / Dev 环境共用，各 App 是控制入口；本机代理仍各设备独立。连接或刷新只读取主机状态，修改需要主机当前版本，冲突后刷新再操作，不自动重发旧配置。

同步只投影 SSH、模型、新会话默认偏好、项目、排序和远程会话定位信息；远程聊天记录通过原有 SSH 协议读取。OAuth 登录、主机指纹信任、全局会话、草稿、工具窗口、运行进程、网络加速启用状态、路由模式和当前线路不进入同步。订阅链接同步后由各端自行下载，手动配置文本直接加密同步。接收配置不会启动 SSH 服务或复制终端进程；正在使用的配置和有未处理草稿的会话延后应用。

云同步依赖上述后台容器和字段配置，编译成功或本地模拟测试不代表云端已开通。用户可在系统云空间管理同步开关和云端数据；关闭 App 内同步不删除已有云端版本。

```sh
node scripts/test.mjs
node scripts/check-localization.mjs
node scripts/check-design-tokens.mjs
```

`test.mjs` 统一运行客户端、原生探针、远端、Markdown、内置功能包和 E2E 测试；可选子集和环境变量见 [tests/README.md](tests/README.md)，真实 SSH 验证见 [tests/ssh/README.md](tests/ssh/README.md)。

开发前请阅读 [AGENTS.md](AGENTS.md)。应用内模型提示词和工具说明使用英文，界面文案放在 `entry/src/main/resources/{base,en_US,zh_CN}`，并通过 `check-localization` 检查。

## 文档

- [内置功能包](plugins/README.md)
- [远端运行时](packages/remote/README.md) / [JSONL 协议](packages/remote/protocol.md)
- [测试说明](tests/README.md) / [SSH 测试](tests/ssh/README.md)
- [开发约定](AGENTS.md) / [第三方许可](THIRD_PARTY_NOTICES.md)

## 安全与限制

- 多台设备使用同一 SSH 用户和同一 Dev/正式环境时共享远端 Agent。连接先探测后台，相同或更高版本且接口兼容时直接复用；App 携带更高 Runtime 版本时先恢复兼容会话，再独立补齐缺失安装，显示等待任务并在空闲后自动切换，无需确认，不降级、不重放任务。同版本不同内容会拒绝切换。不支持安全维护的旧协议或未知标识会保留现有后台并提示原因；详见[远端运行时](packages/remote/README.md#runtime-and-installation)。
- 凭据保存在系统密钥库（HUKS）；首次连接和主机指纹变化需要用户确认。
- MCP 的内部传输不监听网络端口；令牌和环境变量不进入 Agent 工具结果。
- 错误反馈需用户逐次确认，不读取聊天正文、命令输出或设备唯一标识。
- 当前不提供私钥明文导出、SSH Agent 转发、跳板机或全局会话的远程 Durable 多端同步；配置云同步需满足上文接入条件。
