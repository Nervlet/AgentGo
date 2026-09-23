# AgentGo

鸿蒙手机上的远程 SSH 工作台，优先适配阔折叠手机。真实 SSH、远程 Pi Agent 和手机全局助手已接入。

## 当前可用

- 启动直接进入项目工作台，独立起始页、演示入口和模拟执行均已移除。没有 SSH 连接时也可使用独立全局会话。
- **全局会话**独立于机器与项目，手机运行 Pi 轻量核心，通过 App 工具管理项目、会话、模型选择、外观、插件与机器级 AGENTS.md；不需要先添加 SSH。新建草稿在首次发送后才显示到侧栏。
- 全局助手使用已配置且适合手机执行的 API Key 模型，也支持通过 ChatGPT 登录的 OpenAI Codex。Bedrock、Copilot、Vertex 与 Radius 暂不用于手机会话；项目会话保留原支持范围。全局会话暂不提供附件、远程 Skills、压缩与分叉入口。
- 本地 Agent 切出 App 后使用系统短时后台额度继续执行；额度到期会保存上下文和工具回执，返回前台后自动恢复。系统回收后，重新打开 App 会自动恢复未完成的全局任务，无需进入原会话或重发问题。未确认结果的修改会暂停恢复并提示核对，避免重复执行。用户停止或归档的任务不自动恢复。后台额度由系统决定，不承诺无限保活；仅远程任务运行时不申请手机保活。
- 一个项目绑定一台 SSH 机器上的一个工作目录，会话自动继承该环境；更换机器或目录需新建项目。
- 左侧按「SSH 机器 → Project → Session」三级折叠，记住机器和项目的展开状态，同名项目按连接 ID 独立展示；全局会话位于列表底部。
- 侧栏统一「新会话」入口，沿用当前环境；输入框上方分别提供机器、Project、Git 分支入口，在入口上方打开可搜索的小面板。选机器后筛选该机器的项目，选定项目才切换，各环境的草稿单独保留；选择「手机」进入全局会话。
- 草稿可切换本地 Git 分支，也可从已有远程分支创建跟踪分支；切换前检查目录是否有未提交修改及该机器是否有执行中的会话。分支属于实际工作目录，同目录的会话共用；切换后刷新文件、Diff 和 Git 历史。
- 新建项目从输入框上方的 Project 菜单进入，SSH 连接在设置中管理。会话左滑可归档、置顶或取消置顶；侧栏「已置顶」分组可就地展开、收起，并可直接取消置顶，下方继续显示机器与项目树。归档会话在「设置 → 会话归档」中搜索和恢复，旧项目归档也保留恢复入口。
- 支持地址、端口、用户名配置，密码、OpenSSH / PEM 私钥与加密私钥口令认证。
- 首次连接确认 SHA-256 主机指纹；同一地址和端口的指纹变化时重新确认，确认之前不发送登录凭据。
- 真正的交互式 PTY：xterm.js 显示 ANSI / UTF-8 输出，支持输入、窗口尺寸同步和 Ctrl+C / Tab / Esc / 方向键快捷操作。
- 「设置 → 终端外观」提供 JetBrains Mono（默认）、Fira Code、Hack 三款内置 Nerd Font Mono，也可选择系统等宽字体。支持实际图标预览、12–22 号字号、自动保存与恢复默认；字体仅在手机本地加载。
- 一个终端标签组中可打开多个独立 SSH 会话；切换标签或收起侧栏保持连接，关闭标签仅结束对应会话。支持断开和手动重连。
- Project 绑定机器与目录；设置独立管理 SSH 配置。添加 / 编辑连接页面提供“连接测试”，不必先保存即可验证登录。
- 「设置 → 密钥与密码」支持生成 Ed25519、导入 Ed25519 / RSA 私钥、保存密码、复制公钥、重命名、更新密码或私钥口令，以及查看关联连接和删除。
- 连接绑定保存的密钥或密码后，打开会话自动连接，选择凭据后直接继续认证。聊天和终端共用系统解锁；取消或认证失败后保留显式重试，不因切页反复弹出。
- HUKS AES-256-GCM 加密本机凭据，系统身份验证后可复用 5 分钟；离开 App 超过 30 秒锁定。锁定不主动断开已有 SSH 连接。
- 保留紧凑布局、左右面板开合、系统深浅色、项目分组，以及本机任务草稿和历史记录。
- Chat 助手消息采用原生 Markdown 排版，支持标题、强调、引用、列表、链接、表格、行内代码及带高亮和复制的代码块。宽表格和代码可横向滚动，流式更新保留已存在的消息与块；图片显示为手动打开的链接，不自动加载远程资源。

全局助手：**设置 → 模型服务 → 配置 API Key 或登录 OpenAI Codex → 新会话 → 输入框上方选择全局会话 → 选择模型并发送消息**。

Codex 登录：在 OpenAI Codex 卡片获取设备码，打开官方授权页，用 ChatGPT 账号完成登录后返回 App。登录状态保留在本机，凭据经 HUKS 加密并自动续期。默认仅手机全局会话可用；需在卡片中勾选 SSH 机器并保存授权，才可用于对应项目会话。远端只获得短期访问凭据，手机离线或长任务运行至凭据到期时不会在远端自动续期。可用模型和额度由账号决定。

设置中的插件与 AGENTS.md 编辑器和全局助手共用应用服务。修改会通过订阅更新界面；正在编辑的订阅或指令草稿保留，外部修改使用 revision 检查，需重新读取并合并。机器指令位于登录用户的 `~/.pi/agent/AGENTS.md`，项目目录内的 AGENTS.md 由项目 Pi 自动读取；机器指令限制 128 KiB UTF-8，远端需要 Python 3、已保存的 SSH 凭据及已确认的主机指纹。

全局助手每次用户任务默认只暴露 7 个工具：`discover_tools`、`find_targets`、`remote_exec`、`delegate_session`、`read_job`、`wait_jobs`、`cancel_job`。会话、项目、模型、插件、机器指令和设置工具按组加载；工具发现不另调路由模型。远程命令不消耗模型推理，委派会话使用目标 Pi 的模型。新目录先验证并复用已登记项目；委派不会覆盖现有草稿或打断忙碌会话。`send_message` 同样立即返回持久化任务 ID，默认忙时排队，支持取消；委派可通过 `delivery=queue` 选择排队。`received` 表示手机已保存，`accepted` 表示远端已接收，完成与否须查询任务状态。未提交消息重启后按顺序恢复，发送结果不明确时只查询原任务，不自动重发；返回前台会自动同步未完成任务。

应用能力契约位于 `application/capabilities.json`。变更后运行 `node scripts/sync-application-capabilities.mjs` 生成 Pi 工具描述和 ArkTS 定义；构建时检查一致性。`application/tool-definitions.mjs` 可导出 MCP 工具元数据，目前未启动外部 MCP 服务。

远程项目首次使用：**添加 SSH 连接 → 选择目录 → 核对主机指纹 → 输入凭据 → 终端**。已有项目可从左侧新建会话，名称可留空。

免重复输入：**设置 → 密钥与密码 → 生成 / 导入 / 保存 → SSH 连接 → 登录凭据 → 选择并保存**。新生成的密钥需要先将公钥添加到远程账户的 `~/.ssh/authorized_keys`。

## 能力边界

Agent 的模型供应商配置、远端安装、发送、停止与恢复已实现，Pi 完整依赖、macOS ARM / Linux x64 运行包与完整 HAP 已生成。真实 SSH/SFTP、SDK、独立远端进程及受控本地模型联调通过，尚未对本轮版本进行手机与 Linux 实机验收。远端模块说明见 [remote/README.md](remote/README.md)。Git 图、改动和文件浏览界面暂未连接远程数据；当前可以在 SSH 终端使用 git、ls 和远程编辑器完成这些操作，不再展示假数据。

选择“每次连接时输入”的凭据只用于本次连接。保存的凭据加密存于本机，连接配置只保存凭据 ID；新 SSH 会话会自动完成远程认证；凭据锁定时触发一次系统解锁，无需在聊天或终端再次点击连接。加密 OpenSSH 私钥在导入时检查容器格式和公钥，口令在实际 SSH 认证时验证；加密 PEM 私钥在导入时验证口令。第一版不包含私钥导出、云同步、自动安装远程公钥、SSH Agent 转发、跳板机、端口转发或 SFTP 文件管理（底层已增加供 Agent 运行包上传使用的 SFTP）。卸载 / 清除应用数据会丢失本机保存的凭据。终端实时输出仅在内存中保留，应用进程退出后需要重新连接；应用隐藏或切换标签不会主动断开，但系统回收进程或后台网络限制仍可能中断连接。

工作台仅支持当前 v4 数据格式，不再迁移旧版本或读取演示数据。当前真实项目、聊天记录、凭据引用和归档正常保留；无法读取的数据会明确报错并阻止覆盖。

## 构建

目标 HarmonyOS 6.1 / API 23，最低 API 12。将 build-profile.example.json5 复制为 build-profile.json5，用 DevEco Studio 配置自己的设备签名。本机签名文件不纳入版本控制。

    npm ci --prefix mobile-agent
    node scripts/prepare-agent-runtime.mjs
    node scripts/build-hap.mjs

构建使用 Node 22.19+，会从 `mobile-agent/` 的固定版本依赖重建手机 Pi 包（不嵌入 Node）。构建会离线核对终端网页、Markdown 与远端运行包的源码和产物摘要，遗漏重建会明确报错。完整运行包缺失或陈旧时默认构建失败；仅检查 ArkTS/Native 编译可使用 node scripts/build-hap.mjs --compile-only，其产物不代表 Agent 已可用。

首次构建自动下载并校验固定版本的 OpenSSL / libssh2，交叉编译到 .native-deps/，后续构建复用缓存。需要联网、macOS make / Perl 和 DevEco SDK。默认 arm64-v8a；其他安装位置通过 DEVECO_STUDIO_HOME、OHOS_NDK_HOME 指定，额外 ABI 通过 OHOS_ARCH 准备依赖并在项目中配置。


签名产物：entry/build/default/outputs/default/entry-default-signed.hap。

修改终端网页后，用 Node 22.12+ 或当前兼容版本重新打包（DevEco 的 Node 18 不适合 Vite 8）：

    cd web-terminal
    npm ci
    npm run build

本机逻辑测试（密钥兼容性测试需要 macOS OpenSSL 与 clang）：

    node scripts/test.mjs
    node scripts/test.mjs client

Chat Markdown 的解析、代码高亮与原生视图分开维护。已提交离线 JS 产物，正常原生构建不需要额外安装 npm 依赖。修改 `chat-markdown/src/` 后重新生成并测试：

    cd chat-markdown
    npm ci
    npm run build
    npm test

原生核心的真实 SSH 集成测试见 [测试运行说明](tests/ssh/README.md)。

## 模块结构

ArkTS 源码位于 `entry/src/main/ets/`。页面入口负责组织工作台，按功能维护 UI，跨功能的连接与数据能力放在 core。

| 目录 | 职责 |
| --- | --- |
| `pages/Index.ets` | 工作台入口、当前项目与会话、页面生命周期 |
| `app/` | 应用窗口、布局与顶层导航 |
| `features/chat/` | 聊天、Markdown 视图、长会话定位和语音输入 |
| `features/terminal/` | 终端 UI、Web 桥接、外观与视图状态 |
| `features/projects/` | 项目树、会话管理、新建与编辑表单 |
| `features/settings/`、`features/connections/` | 设置主从布局、连接编辑、凭据与账号管理、SSH 认证界面 |
| `features/workbench/` | 工具区域及终端、Git、文件入口 |
| `core/application/` | 共享应用状态、操作分发、插件公开接口与统一参数校验 |
| `core/instructions/` | 远端 AGENTS.md 读取、带版本校验的原子保存与变更通知 |
| `core/ssh/` | 终端会话、通用 exec/上传通道、主机信任和 Native 接口 |
| `core/agent/` | Pi 协议、安装与恢复、模型供应商配置、会话缓存 |
| `core/credentials/` | HUKS 加密、系统解锁、密钥与密码生命周期 |
| `core/workspace/`、`core/storage/` | 当前工作台模型、项目关系与持久化 |
| `shared/` | 通用图标、对话框和编辑状态 |
| `vendor/chat-markdown/` | 自动生成的离线解析器，修改源文件后重新构建 |

`core` 不依赖页面或 feature 组件。Native SSH 与密钥实现继续位于 `entry/src/main/cpp/`；`remote/` 是独立的远端 Pi 服务；`mobile-agent/` 提供在本地 ArkWeb 中执行的 Pi 核心和受控原生桥接；`web-terminal/`、`chat-markdown/` 是对应生成产物的源码。旧 `prototype/` 已移除。

`tests/` 按功能组织客户端回归，`remote/tests/` 和 `chat-markdown/test/` 随各自子项目维护。统一通过 `node scripts/test.mjs` 执行，也可选择 `client`、`remote`、`markdown`、`e2e`。真实 SSH 探针仍需按 [测试运行说明](tests/ssh/README.md) 显式启动本地测试服务器。

第三方版本与许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
