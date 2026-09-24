# AgentGo

面向 HarmonyOS 手机与折叠屏的 SSH 和 Coding Agent 工作台。项目会话在远程机器运行 Pi，全局会话在手机运行 Pi 轻量核心；两者共享模型服务配置和应用能力。

## 使用方式

| 场景 | 从哪里开始 | 执行位置 |
| --- | --- | --- |
| 全局助手 | 设置 → 模型服务，配置账号；新建会话时选择手机 | 手机，可通过工具管理 App、执行远程命令或委派项目会话 |
| 项目开发 | 设置 → SSH 连接；在会话上方的 Project 菜单选择远程目录 | SSH 机器，项目绑定一台机器的一个目录 |
| 终端与代码查看 | 打开会话右侧工具区 | 文件浏览、Diff、Git 历史和交互式终端均读取真实远程数据 |

侧栏按「机器 → 项目 → 会话」组织，全局会话在底部，置顶分组可折叠。未发送的草稿不会占用侧栏；会话左滑可归档、置顶或取消置顶。归档入口位于侧栏底部、设置旁边，支持按层级恢复和彻底删除；彻底删除会清理手机与对应远程 Pi 会话，保留项目代码。

展开且宽度足够时使用左右分栏，窄屏逐级进入；折叠或调整窗口不重置当前会话、表单和 SSH 连接。布局与组件约定见 [AGENTS.md](AGENTS.md)。

## 主要能力与边界

- **项目会话**：流式 Markdown、工具过程与文件 Diff、文件上传、图片输入、会话分叉、上下文压缩、Skills 与快捷命令。工作目录的 Git 分支可在草稿阶段切换，切换前检查未提交修改和运行中的任务。
- **全局助手**：独立于 SSH 项目；应用工具按组发现，支持异步远程命令与会话委派。全局会话暂不提供附件、远程 Skills、压缩与分叉入口。后台使用系统短时执行额度；回到前台或重新启动后恢复未完成任务。结果不明确的修改会暂停并提示核对，用户停止或归档的任务不会自动恢复。
- **模型服务**：支持当前锁定 Pi 版本中的 API Key provider，以及 OpenAI Codex 设备码登录。手机可用模型受本地运行时支持范围限制。Codex 默认授权手机，需在模型服务中勾选 SSH 机器后才能用于对应项目；远端只接收短期凭据，不负责刷新授权。
- **SSH 与终端**：密码、OpenSSH / PEM 私钥、加密私钥口令、主机指纹确认、真实 PTY、终端标签和快捷键。新生成的公钥需自行配置到远程账户。终端输出保留在内存，进程退出后需要重新连接。
- **应用外观**：设置中统一调整主题、界面字号、终端字体与字号；字体资源随 App 离线提供。
- **插件**：网络代理按需开启，仅作用于应用及指定远程 Agent 请求；会话自动命名默认开启。插件按包维护，配置经共享服务同步到界面与 Agent，详见 [plugins/README.md](plugins/README.md)。
- **机器指令**：设置中编辑手机或 SSH 机器的 AGENTS.md。远程机器指令位于 `~/.pi/agent/AGENTS.md`，项目目录的 `AGENTS.md` 由 Pi 另行读取。保存检查版本冲突并保留未保存草稿。

凭据经 HUKS 加密保存；系统身份验证可复用 5 分钟，离开 App 超过 30 秒锁定凭据，不主动断开已有连接。首次连接和主机指纹变化需确认后才发送 SSH 凭据。卸载或清除应用数据会丢失本机凭据；当前不提供私钥导出、云同步、SSH Agent 转发、跳板机或端口转发。

远程任务可在手机断开后继续执行，本地任务能否持续在后台运行取决于系统。远程运行包支持 macOS ARM64 和 Linux x64，自动安装与升级遵循版本校验及空闲切换规则，详见 [远端服务说明](packages/remote/README.md)和 [JSONL 协议](packages/remote/protocol.md)。

## 开发与构建

目标 HarmonyOS 6.1 / API 23，最低 API 12；当前原生构建支持 arm64-v8a。开发环境需要 macOS、DevEco Studio、Node 22.21+、npm 11+、make / Perl / clang，以及 Go 1.26+（首次构建 Mihomo 工具链）。

1. 将 `build-profile.example.json5` 复制为 `build-profile.json5`，在 DevEco Studio 配置设备签名和项目依赖。本机签名与构建缓存不提交。
2. 在仓库根目录准备手机和远程运行组件，再构建完整安装包：

```sh
npm ci --prefix packages/mobile-agent
node scripts/prepare-agent-runtime.mjs
node scripts/build-hap.mjs
```

签名产物：`entry/build/default/outputs/default/entry-default-signed.hap`。

首次准备会联网下载并校验固定版本依赖，后续复用缓存。远程机器直接使用随包提供的 Node、Pi 和插件，无需在服务器执行 npm 安装。自定义 DevEco / Native SDK 位置使用 `DEVECO_STUDIO_HOME` / `OHOS_NDK_HOME`。

完整构建检查终端、Markdown 和远程运行包的源码与产物摘要；缺失或陈旧会报错。`node scripts/build-hap.mjs --compile-only` 只用于编译检查，其产物不代表远程 Agent 已可用。

## 修改入口

| 修改内容 | 源码位置与操作 |
| --- | --- |
| 页面、原生交互 | `entry/src/main/ets/`，修改后构建 HAP |
| SSH / 凭据 Native 实现 | `entry/src/main/cpp/` |
| 手机 Pi | `packages/mobile-agent/`；HAP 构建自动重建 |
| 远程 Pi / 内置插件 | `packages/remote/src/`、`plugins/packages/`；重跑 `prepare-agent-runtime.mjs` |
| 终端网页 | `packages/web-terminal/`；运行 `npm ci --prefix packages/web-terminal`、`npm run build --prefix packages/web-terminal` |
| Markdown 解析器 | `packages/chat-markdown/`；运行 `npm ci --prefix packages/chat-markdown`、`npm run build --prefix packages/chat-markdown` |
| 应用工具契约 | `packages/application/capabilities.json`；运行 `node scripts/sync-application-capabilities.mjs` |
| 模型目录 | 锁定 Pi 依赖更新后运行 `node scripts/sync-agent-providers.mjs` |

生成的模型目录、工具定义、Markdown 解析器和离线网页应通过对应脚本更新，不手工修改。应用工具元数据可导出为 MCP 格式，目前没有启动外部 MCP 服务。工作台仅支持当前 v4 数据格式，读取失败会阻止覆盖，不提供旧版本自动迁移。

## 模块职责

根目录保留鸿蒙工程、插件和工程工具，独立构建模块统一放在 `packages/`：

```text
AppScope/          应用配置与资源
entry/             鸿蒙原生 App
hvigor/            鸿蒙构建配置
packages/
  application/     跨端工具能力契约
  mobile-agent/    手机 Pi 核心
  remote/          远端 Pi 服务
  web-terminal/    终端网页
  chat-markdown/   Markdown 解析器
plugins/           按包组织的插件
scripts/           仓库构建与同步脚本
tests/             客户端与跨模块回归
third_party/       第三方许可证
```

以下目录均相对于 `entry/src/main/ets/`：

| 层 | 职责 |
| --- | --- |
| `pages/` | 页面生命周期、交互状态与组件组装 |
| `app/` | 应用运行时组装、历史操作协调、窗口与顶层导航 |
| `features/` | chat / terminal / projects / settings / connections / archives / workspace / workbench 的界面、展示模型和视图适配器 |
| `core/application/` | UI 与 Agent 共用的应用状态、操作、异步任务及插件服务 |
| `core/agent/`、`core/ssh/` | 本地与远程 Agent、协议、连接、安装和恢复 |
| `core/credentials/`、`core/network/`、`core/instructions/` | 凭据、网络和机器指令能力 |
| `core/workspace/`、`core/storage/`、`core/settings/` | 工作台数据规则、持久化和外观配置 |
| `shared/` | 通用组件、图标与交互基础模型 |

`core` 不依赖 `pages`、`features` 或 `app`；由 `app` 组装运行时和必要的平台回调。模块边界由测试检查。表单焦点、导航和提示归界面，业务规则与持久化归服务。

## 测试

```sh
node scripts/test.mjs
```

统一运行客户端、手机 Pi、远端、Markdown、插件和本地进程 E2E 测试；可选择 `client`、`remote`、`markdown`、`plugins`、`e2e` 子集。依赖准备、环境变量及验收范围见 [tests/README.md](tests/README.md)，真实 SSH 探针见 [tests/ssh/README.md](tests/ssh/README.md)。逻辑测试不替代原生编译与真机宽窄屏、键盘及后台恢复验证。

第三方来源与许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
