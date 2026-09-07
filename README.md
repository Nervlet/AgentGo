# Nervlet

鸿蒙手机上的 SSH + 内置 pi Agent 工作台。采用原生 ArkUI，优先适配阔折叠手机：手机保存任务、草稿和交互状态，远程机器承担代码和 Agent 的执行环境。

## 本次实现

- 首次启动为空工作台，添加和编辑 SSH 主机配置，选择 Project 与运行位置创建本机任务，新会话固定使用 pi，不提供 Agent 类型选择。
- 对话优先。宽屏可同时显示对话与工具，拖动中间分隔条调整宽度；窄屏一次显示一页，保留“返回对话”。
- 左侧会话按 Project 折叠分组。项目可绑定多台 SSH 主机及多个目录，支持默认运行位置；旧会话自动迁移，保持原运行位置与记录。
- 左侧栏底部“设置”进入独立页面，按“设置首页 → SSH 连接 → 添加/编辑连接”逐级导航；返回后恢复原工作台。项目通过连接和远程目录指定运行位置，体验/退出示例位于设置首页。
- 顶部任务栏可隐藏，从输入框“更多”或工具菜单恢复。输入框操作行支持直接开关工作区，底部不额外占一行。左侧任务列表采用覆盖抽屉，切任务不挤压工作区。
- 工具标签位于右侧，44vp 图标栏 / 104vp 文字栏，支持完全隐藏和恢复。右侧只有一个“终端”标签，内部通过一行横向标签直接切换多个终端，当前标签显示关闭按钮，右端“＋”新建；支持横向滑动并记住上次选择。各终端输入和输出独立，同一主机与目录的任务共享终端；改动视图跟随当前任务。
- 工具类型包括终端、改动、Git 图、文件树和文件预览。终端底部只有命令输入框与执行按钮。
- 只读文件预览支持 TS/JS、JSON、Markdown 基础语法高亮、固定行号及长行横向滚动；原文可选中复制，配色随系统深浅色切换。
- 使用 ArkData Preferences 保存连接配置、任务记录、草稿、终端输入及标签；长内容分片存储，保存操作串行化。
- 麦克风按钮调用系统离线中文语音识别。首次主动使用时请求权限，最终文字只回填草稿；完成、取消、离开应用后停止并释放识别引擎。
- 深浅色跟随系统，使用中性灰工作区、紧凑间距与原生触控区域。

## 当前能力边界

**此版本完成工作台界面和本机交互，没有实现真实 SSH 传输、pi 运行时或远程 Agent 协议。** 保存连接不会连接主机；真实连接下的任务要求保留为草稿，命令执行不可用。不会收集或保存 SSH 密码、私钥。

空态中的“体验示例”提供明确标注的本地示例，用于检查消息、操作确认、多终端、Git 和文件浏览。示例执行与输出不来自远程机器。示例可与真实连接配置并存，不覆盖已有任务。

`SshCore.ets` 与 C++ 模块仍保留 `not-implemented` 边界；`TerminalPane.ets` / `web-terminal` 中已有 ArkWeb + xterm.js 传输入口保留，供后续真实 PTY 接入。新版工具面板目前以原生文本显示示例终端，尚非交互式 SSH PTY。

## 构建与运行

项目目标 HarmonyOS 6.1 / API 23，最低兼容 HarmonyOS 5.0 / API 12。首次检出时，将 `build-profile.example.json5` 复制为 `build-profile.json5`，再使用 DevEco Studio 打开项目根目录，配置自己的设备签名，运行 `entry`。本机签名配置不纳入版本控制。

macOS 已安装 DevEco Studio 时，可使用其配套 Node 执行：

```sh
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node scripts/build-hap.mjs
```

安装位置不同时设置 `DEVECO_STUDIO_HOME`。构建使用现有项目签名配置，输出为 `entry/build/default/outputs/default/entry-default-signed.hap`。签名是否能安装到其他设备取决于自己的调试签名授权。

本机逻辑测试：

```sh
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node --test tests/*.test.cjs tests/*.test.mjs
```

测试使用 DevEco 配套 TypeScript 转译模型和服务，以模拟 Preferences/语音引擎验证存储及生命周期；不会录音或连接远程机器。原生语音、软键盘与折叠屏切换仍需在目标真机验证。

如修改保留的 xterm.js 终端资源：

```sh
cd web-terminal
npm ci
npm run build
```

## 代码入口

```text
entry/src/main/ets/
  pages/Index.ets                  页面、抽屉、连接/任务表单与布局状态
  components/ConversationPane.ets 对话、操作确认、输入区
  components/ToolWorkspacePane.ets 右侧工具栏与各类工具视图
  components/CodePreviewPane.ets  原生代码高亮、行号与滚动
  model/SyntaxHighlight.ets       无损本地语法分词
  components/WorkbenchIcon.ets    统一线条图标
  model/WorkbenchModels.ets       任务、工具会话与显式示例数据
  service/WorkbenchStore.ets      本机持久化
  service/VoiceInputService.ets   系统语音识别生命周期
  service/SshCore.ets             现有原生 SSH 模块边界
```

完整交互规则和真机检查项见 [docs/interaction.md](docs/interaction.md)。
