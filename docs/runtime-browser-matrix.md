# AgentGo Runtime 与浏览器方案

[返回项目首页](../README.md) · [开发与发布](development.md)

横轴是使用 AgentGo 的客户端，纵轴是任务实际执行的位置。两张表按相同行顺序排列。`—` 表示不是该客户端的本机执行环境。标为「计划」或「待验证」的能力尚未作为已交付功能。

## Runtime

| 执行端 ↓ / 客户端 → | 手机 | 普通平板 | 鸿蒙 PC / 2in1 |
| --- | --- | --- | --- |
| **手机本机 App** | App 内 Agent，无需 Node | — | — |
| **普通平板本机 App** | — | App 内 Agent，无需 Node | — |
| **鸿蒙 PC / 2in1 本机 App** | — | — | App 内 Agent，无需 Node；符合系统要求并授权后可用工作区 Shell |
| **鸿蒙 PC / 2in1 本机 HiShell** | — | — | OpenHarmony ARM64 Pi Runtime + Harmonybrew Node 26+ |
| **鸿蒙 PC / 2in1 本机融合开发引擎** | — | — | 标准 Linux Pi Runtime，自带 Node |
| **远端 macOS ARM64** | macOS Pi Runtime，自带 Node | macOS Pi Runtime，自带 Node | macOS Pi Runtime，自带 Node |
| **远端兼容 Linux x64 / ARM64** | Linux Pi Runtime，自带 Node | Linux Pi Runtime，自带 Node | Linux Pi Runtime，自带 Node |
| **远端 SSH 可连，但不满足 Runtime 要求** | SSH 终端、可用的文件操作；无 Agent | SSH 终端、可用的文件操作；无 Agent | SSH 终端、可用的文件操作；无 Agent |

- **本机 App**：本机 Agent 需要 HarmonyOS API 14+。仅 PC / 2in1 在 API 26.0.1+、系统支持并授权时开放 `local_shell`，范围仍限于「文件 → 本机」工作区。
- **HiShell**：使用显式配置的同机 SSH 连接。MOR-M1 的 Dev 构建已验证 Runtime 安装、握手和会话同步。当前需提前安装兼容的 Harmonybrew Node；计划在 Harmonybrew 已存在但缺少兼容 Node 时，提供确认后一键安装，并重新验证 OpenHarmony ARM64、Node 26+ 和 `node:sqlite`。不静默安装 Harmonybrew、不改系统安全设置。
- **融合开发引擎**：设置入口仍独立，便于配置本机转发端口；连接后按标准 Linux 处理。内核、glibc 和工具要求与[普通远端 Runtime](../packages/remote/README.md#runtime-and-installation)一致，不维护专用包。

## 浏览器

| 执行端 ↓ / 客户端 → | 手机 | 普通平板 | 鸿蒙 PC / 2in1 |
| --- | --- | --- | --- |
| **手机本机 App** | App 内 ArkWeb（计划） | — | — |
| **普通平板本机 App** | — | App 内 ArkWeb（计划） | — |
| **鸿蒙 PC / 2in1 本机 App** | — | — | App 内 ArkWeb 默认；海泰可选开启（计划） |
| **鸿蒙 PC / 2in1 本机 HiShell** | — | — | 复用同机 AgentGo 的浏览器：ArkWeb 默认，海泰可选开启（计划，先验证 ArkWeb） |
| **鸿蒙 PC / 2in1 本机融合开发引擎** | — | — | Linux 子系统内 `agent-browser` + 无头 Chrome（真机待验证） |
| **远端 macOS ARM64** | Mac 上的 `agent-browser` + 无头 Chrome | Mac 上的 `agent-browser` + 无头 Chrome | Mac 上的 `agent-browser` + 无头 Chrome |
| **远端兼容 Linux x64 / ARM64** | Linux 主机上的 `agent-browser` + 无头 Chrome | Linux 主机上的 `agent-browser` + 无头 Chrome | Linux 主机上的 `agent-browser` + 无头 Chrome |
| **远端 SSH 可连，但不满足 Runtime 要求** | 无浏览器工具 | 无浏览器工具 | 无浏览器工具 |

- **ArkWeb**：使用独立的 App 内浏览器页面，不复用 Agent 引擎或 Markdown 预览的 WebView。自动化以 API 26.0.0+ 和实际可用能力为准，只操作 AgentGo 自己打开的网页。
- **海泰**：默认关闭，只在支持的 PC / 2in1 上提供选项。优先验证逐标签页授权的扩展中继；仅开启设置不等于授权标签页，不开放整浏览器调试口。普通平板即使能安装海泰，也不视为支持自动化。
- **HiShell**：目前无浏览器操作。计划通过已有认证的 Runtime 通道把有限的浏览器请求交给同机 App，不在 HiShell 装 Chrome。只有显式配置为本机 HiShell 的会话可以调用；App 不可用或授权撤销时，浏览器工具明确返回不可用，不影响其他工具。
- **Linux / macOS**：浏览器默认跟随执行端，不因客户端类型而切换，也不调用客户端的 ArkWeb 或海泰。融合开发引擎复用普通 Linux 浏览器后端，只单独验证运行依赖和沙箱，不放宽权限。
- **网页访问**：公开网页的搜索和抓取与浏览器操作分开，可独立适配，不依赖无头 Chrome、ArkWeb 或海泰。
