# Nervlet

鸿蒙手机上的远程 SSH 工作台，优先适配阔折叠手机。真实 SSH 和内置 Pi Agent 第一版已接入；完整运行包已生成，本机真实链路验证通过，手机设备验收待完成。

## 当前可用

- 启动直接进入项目工作台，独立起始页、演示入口和模拟执行均已移除。没有连接时直接添加 SSH 配置。
- 一个项目绑定一台 SSH 机器上的一个工作目录，会话自动继承该环境；更换机器或目录需新建项目。旧的多位置项目升级时自动拆分，保留会话和终端历史，并在本地保留迁移前备份。
- 左侧导航按「机器 → 项目目录 → 会话」分组，记住机器和项目的展开状态；机器旁添加项目会预选该连接，项目旁新建会话，长按机器管理连接。
- 新建项目、新建会话使用居中悬浮对话框；重命名、归档、历史清理和项目设置在左侧栏内完成。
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

首次使用：**添加 SSH 连接 → 选择目录 → 核对主机指纹 → 输入凭据 → 终端**。已有项目可从左侧新建会话，名称可留空。

免重复输入：**设置 → 密钥与密码 → 生成 / 导入 / 保存 → SSH 连接 → 登录凭据 → 选择并保存**。新生成的密钥需要先将公钥添加到远程账户的 `~/.ssh/authorized_keys`。

## 能力边界

Agent 的模型账号、远端安装、发送、审批、停止与恢复已实现，Pi 完整依赖、macOS ARM / Linux x64 运行包与完整 HAP 已生成。真实 SSH/SFTP、SDK、独立远端进程及受控本地模型联调通过，尚未对本轮版本进行手机与 Linux 实机验收。远端模块说明见 [remote/README.md](remote/README.md)。Git 图、改动和文件浏览界面暂未连接远程数据；当前可以在 SSH 终端使用 git、ls 和远程编辑器完成这些操作，不再展示假数据。

选择“每次连接时输入”的凭据只用于本次连接。保存的凭据加密存于本机，连接配置只保存凭据 ID；新 SSH 会话会自动完成远程认证；凭据锁定时触发一次系统解锁，无需在聊天或终端再次点击连接。加密 OpenSSH 私钥在导入时检查容器格式和公钥，口令在实际 SSH 认证时验证；加密 PEM 私钥在导入时验证口令。第一版不包含私钥导出、云同步、自动安装远程公钥、SSH Agent 转发、跳板机、端口转发或 SFTP 文件管理（底层已增加供 Agent 运行包上传使用的 SFTP）。卸载 / 清除应用数据会丢失本机保存的凭据。终端实时输出仅在内存中保留，应用进程退出后需要重新连接；应用隐藏或切换标签不会主动断开，但系统回收进程或后台网络限制仍可能中断连接。

旧版本的真实项目和任务继续保留，旧演示记录隐藏，不覆盖用户数据。

## 构建

目标 HarmonyOS 6.1 / API 23，最低 API 12。将 build-profile.example.json5 复制为 build-profile.json5，用 DevEco Studio 配置自己的设备签名。本机签名文件不纳入版本控制。

    node scripts/prepare-agent-runtime.mjs
    node scripts/build-hap.mjs

完整运行包缺失或陈旧时默认构建失败；仅检查 ArkTS/Native 编译可使用 node scripts/build-hap.mjs --compile-only，其产物不代表 Agent 已可用。

首次构建自动下载并校验固定版本的 OpenSSL / libssh2，交叉编译到 .native-deps/，后续构建复用缓存。需要联网、macOS make / Perl 和 DevEco SDK。默认 arm64-v8a；其他安装位置通过 DEVECO_STUDIO_HOME、OHOS_NDK_HOME 指定，额外 ABI 通过 OHOS_ARCH 准备依赖并在项目中配置。

签名产物：entry/build/default/outputs/default/entry-default-signed.hap。

修改终端网页后，用 Node 22.12+ 或当前兼容版本重新打包（DevEco 的 Node 18 不适合 Vite 8）：

    cd web-terminal
    npm ci
    npm run build

本机逻辑测试（密钥兼容性测试需要 macOS OpenSSL 与 clang）：

    /Applications/DevEco-Studio.app/Contents/tools/node/bin/node --test tests/*.test.cjs tests/*.test.mjs

Chat Markdown 的解析、代码高亮与原生视图分开维护。已提交离线 JS 产物，正常原生构建不需要额外安装 npm 依赖。修改 `chat-markdown/src/` 后重新生成并测试：

    cd chat-markdown
    npm ci
    npm run build
    npm test

原生核心的真实 SSH 集成测试见 [测试运行说明](tests/ssh/README.md)。

## 模块结构

| 模块 | 职责 |
| --- | --- |
| pages/Index.ets | 页面导航、项目与会话组织、布局状态 |
| components/TerminalPane.ets | ArkWeb 终端与原生输入的桥接 |
| components/SshConnectionPane.ets | 指纹确认、认证、错误与重连界面 |
| service/ssh/SshSessionManager.ets | 按终端 ID 管理连接、订阅、历史、取消与重连 |
| service/ssh/KnownHostsStore.ets | 独立保存每个地址和端口的主机指纹 |
| service/ssh/SshTransport.ets | 可替换、可测试的 SSH 传输接口 |
| service/SshCore.ets、cpp/ssh_core.cpp | ArkTS 与 Native 的薄桥接 |
| cpp/ssh/Session.cpp | 工作线程中的 TCP、SSH 握手、认证、PTY 与清理 |
| web-terminal/ | xterm.js 渲染、输入事件、尺寸同步、离线 Nerd Font 加载与切换 |
| model/TerminalPreferences.ets、service/TerminalPreferencesStore.ets | 字体白名单、字号范围与独立原子持久化 |
| components/TerminalAppearancePage.ets | 字体选择、字号与原生预览，复用设置的宽窄屏导航 |
| service/WorkbenchStore.ets | 连接配置、项目、任务及界面状态持久化 |
| components/CredentialsPage.ets | 独立的凭据列表、编辑与详情页面 |
| service/credentials/CredentialVault.ets | 凭据生命周期、解锁租期、并发写入与读取边界 |
| service/credentials/HuksCredentialCipher.ets | HUKS 管理加密密钥，AES-GCM 加解密与 ID 绑定 |
| service/credentials/DeviceCredentialStorage.ets | 密文文件的原子替换存储 |
| service/credentials/DeviceVaultAccess.ets | 系统指纹 / 面容 / 锁屏密码验证 |
| cpp/credentials/ | OpenSSL 密钥生成、格式检查、公钥与指纹提取，异步 NAPI |

第三方版本与许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
