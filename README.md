# AgentGo

面向 HarmonyOS 手机与折叠屏的 SSH 和 Coding Agent 工作台。项目会话在远程机器运行 Pi，全局会话在手机运行 Pi 轻量核心；两者共享模型服务配置和应用能力。

## 使用方式

| 场景 | 从哪里开始 | 执行位置 |
| --- | --- | --- |
| 全局助手 | 设置 → 模型服务，配置账号；新建会话时选择手机 | 手机，可通过工具管理 App、执行远程命令或委派项目会话 |
| 项目开发 | 设置 → SSH 连接；在会话上方的 Project 菜单选择远程目录 | SSH 机器，项目绑定一台机器的一个目录 |
| 终端与代码查看 | 打开会话右侧工具区 | 手机与 SSH 共用文件浏览、Diff、Git 历史和交互式终端；端口面板管理 SSH 转发 |

侧栏按「机器 → 项目 → 会话」组织，全局会话在底部，置顶分组可折叠。未发送的草稿不会占用侧栏；会话左滑可归档、置顶或取消置顶。归档入口位于侧栏底部、设置旁边。归档状态只属于会话，机器和项目按其中的归档会话分组；可直接恢复单个会话，也可批量恢复或删除当前列表。项目管理的归档操作只处理已开始的普通会话，保留未发送草稿。彻底删除统一清理手机与对应远程 Pi 会话，保留项目代码；删完项目的最后一条记录时移除 App 中的项目入口和绑定，仍有普通会话或草稿时保留项目。删除前保存进度，丢失回执或本机清理失败时保留「继续清理」入口；确认远端已删除后不再显示恢复。批量删除保留成功结果，失败的会话逐条重试。原 SSH 连接已移除的归档可删除本机记录，也可在机器行一次清理该连接的遗留本机记录；两者都保留远程内容。

置顶会话优先显示，最近会话最多保留 8 个显式访问记录，后台回复不打乱顺序。运行状态在会话行显示，与选中高亮分开；断线或重启后的旧运行状态显示「待同步」，不当作已结束。完成后的「新回复」保留到对应正文在前台可见；收起的机器、项目和全局分组显示新回复数，便于找到最近列表之外的结果。

项目内和全局会话按最近成功的手动发送排序，补充指导、后续队列及附件消息也计入；仅打开会话不改变主列表，后台回复、自动恢复和重命名也不挪位置。置顶保持原有固定顺序。发送顺序及已知的本轮开始时间会保存，尚未发送的会话保留原有相对顺序，不用回复时间伪造发送历史。

图片附件在输入区显示缩略图，可预览、移除或在上传失败后重试；发送后与文字保留在同一条消息中，点图查看大图。普通附件显示文件名，点开查看路径。上传路径和模型使用的图片尺寸说明不占用聊天正文。

项目会话和手机全局助手也会展示工具返回的图片，包括浏览器截图。图片直接显示在聊天中，收起执行过程仍可看到，点图按需读取原图；重新打开会话时从 Pi 原始记录恢复。聊天同步只传图片引用和缩略图，不重复保存原图。

执行过程中，工具和思考内容默认收起，阶段进展文字按原顺序完整、流式显示在主聊天列表中，不受小窗口高度限制。整轮正常完成后收起过程并独立保留最终回答，可重新展开查看历史；失败或中断保留进展与错误。查看过程或选中文字时暂缓自动收起，回到最新后再归拢；手动收起或展开、折屏和切换会话保留阅读状态。

展开且宽度足够时使用左右分栏，窄屏逐级进入；折叠或调整窗口不重置当前会话、表单和 SSH 连接。设置采用统一的标题、连续列表和详情表单；宽屏正文铺满侧栏以外的空间并保留统一页边距，窄屏逐级返回。MCP、AGENTS.md、代理订阅、模型服务、凭据和 SSH 连接的编辑草稿按设备与配置在本机加密暂存，离开页面或重启后可继续编辑；只有点击保存才写入实际配置。布局与组件约定见 [AGENTS.md](AGENTS.md)。

## 主要能力与边界

- **项目会话**：流式 Markdown、工具过程与文件 Diff、文件上传、图片输入、会话分叉、上下文压缩、Skills 与快捷命令。历史直接读取 Pi 原生 JSONL，翻到边缘自动继续加载，保留阅读位置；右侧目录覆盖整段会话并显示当前可见范围，拖动预览、松手定位，正文和工具详情按需加载。加载失败可重试，“回到最新”定位真实会话末尾。不再用 App 事件日志容量限制远程会话长度。工作目录的 Git 分支可在草稿阶段切换，切换前检查未提交修改和运行中的任务。
- **本轮文件修改**：SSH 项目每轮结束后可独立展开全部变更文件，点击文件打开侧栏 Diff，并固定到所选用户消息对应的轮次。远端用独立 Git 对象保存执行前后的工作区净变化，涵盖工具和命令造成的修改；后续提交或编辑不改变历史差异，不操作项目暂存区或提交。Git 项目覆盖仓库内已跟踪与未忽略的未跟踪文件，普通目录遵循 Git 忽略规则；项目外文件、被忽略的未跟踪文件不包含在内，同时发生的外部修改也可能计入。快照随远端会话保存和删除；已有历史或快照失败的轮次明确提示无法查看，不补造基线。侧栏另可切换「全部未提交 / 未暂存 / 已暂存」，读取当前 Git 状态；手机工作区支持这三种 Git 范围，尚未记录本轮快照。单文件差异最多预览 4,000 行 / 256 KB，较大时显示截断提示。
- **全局助手**：手机端需要 HarmonyOS API 14 或更新版本；独立于 SSH 项目；模型只暴露 Codemode 一个工具入口，App 与 MCP 工具均在脚本内发现和调用，支持异步远程命令与会话委派。Codemode 可用 JavaScript 组合工具、并行查询和筛选结果；脚本在独立 QuickJS/WASM 沙箱中运行，不直接访问手机文件或网络。App 查询最多并行 3 项，配置修改顺序执行；每段脚本限时 60 秒、最多调用 24 次工具。手机工作区通过原生桥提供文件工具；全局会话暂不提供聊天附件、远程 Skills、压缩与分叉入口。后台使用系统短时执行额度；回到前台或重新启动后恢复未完成任务。执行进度使用 Pi Durable 1.0（实验性）与原生 SQLite 保存，包含模型消息、提交 ID、任务检查点和 Codemode 会话存储；暂停关闭引擎，明确停止会取消持久任务。修改使用稳定操作 ID 核对原生回执，结果不明确时提示查询原任务；整段 Codemode 脚本不会在中断后自动重跑。单次任务不限制模型请求和业务工具调用总次数，原生回执在 Pi 确认保存结果后清理；可手动停止，用户停止或归档的任务不会自动恢复。恢复时以 Pi 的提交和任务状态核对是否仍需继续；模型服务失效时可在暂停状态重新选择后继续原提交。
- **手机工作区**：全局会话与 SSH 项目共用右侧文件、Diff、Git 历史和多标签终端。所有手机会话共享 `/workspace`，归档或删除会话不会删除文件。文件浏览、预览、新建、导入导出与 UTF-8 编辑走原生文件接口，无需启动 Linux；文本编辑上限 256 KiB，保存前核对版本并原子替换，冲突保留草稿。每个工作区保留当前文件的未保存草稿，仅在本次 App 运行中保留。系统文件选择器支持复制导入（每个最多 50 MiB、每次最多 10 个、同名自动改名）和导出；二进制可预览状态和导出，不作为文本编辑。仅访问应用工作区，不直接挂载手机共享目录或其他应用数据；卸载或清除 App 数据会删除工作区，重要文件请导出。
- **快速模式**：在会话的模型选择面板切换，支持的 OpenAI / Codex 模型显示原生开关，默认关闭。选择随会话保存，手机全局会话和 SSH 项目会话均生效；切换到不支持的模型会关闭。开启请求优先处理，保留原思考强度，可能增加费用或额度消耗，实际速度由服务端决定。

- **模型服务**：支持当前锁定 Pi 版本中提供对话模型的 API Key provider，以及 OpenAI Codex 设备码登录、OpenAI 的 Sign in with ChatGPT 浏览器登录。两种登录各自保存授权；新的 OpenAI 登录仅显示账号与当前 Pi 目录共同支持的模型，使用公共 Responses API。手机可用模型受本地运行时支持范围限制。登录授权默认用于手机，需在模型服务中勾选 SSH 机器后才能用于对应项目；远端只接收短期凭据，不负责刷新授权。
- **SSH 与终端**：密码、OpenSSH / PEM 私钥、加密私钥口令、主机指纹确认、真实 PTY、终端标签和快捷键。SSH 与本机 Linux 终端共用可隐藏、左右分立的两行悬浮辅助按键：左侧为 Esc / Tab、Ctrl / Fn、Alt 和常用符号，右侧为倒 T 形方向键（上方 ↑、下方 ← ↓ →）、Home / End、PgUp / PgDn 和收起按钮；文字按实际字体大小测量并留足宽度，不截断标签。Fn 切换 F1–F12，两侧可独立横向滑动；中间留空且可正常触摸终端。无整块背景，按键底色半透明、文字保持清晰，不独占终端布局空间。Ctrl / Alt 点亮后作用于下一次输入（如 Ctrl+C、Alt+B），可叠加；只修饰单个 ASCII 输入，不改动中文输入或整段粘贴。隐藏按键栏、切换终端或离开前台会取消，点辅助键不主动弹出或关闭软键盘。收起后可从右下角重新展开；软键盘弹出时终端页面整体缩小，辅助按键栏和展开按钮留在键盘上方。显示状态在本次 App 运行期间共用；按键浮层会覆盖底部部分输出，可收起查看，展开或收起不改变终端行列数、不重建终端连接或清空滚动位置。新生成的公钥需自行配置到远程账户。终端输出保留在内存，进程退出后需要重新连接。
- **删除 SSH 连接**：确认后同步删除该连接的本机会话（含归档）、草稿、Agent 缓存、终端标签及项目绑定。其他机器、全局会话、共享附件和密钥密码保留；不删除远程 Pi 会话或项目文件，也不停止远端任务。存在未保存文件时需先保存或放弃；本机保存失败则保留连接与记录。
- **文件编辑**：文件预览点「编辑」后可修改并保存不超过 64 KiB / 4,000 行的完整 UTF-8 普通文件。编辑读写直接走 SFTP，不依赖远端 Shell 脚本、系统 Python / Node 或 Agent 组件；目录浏览、只读预览和 Git 工具仍沿用已有 SSH 读取方式。保留 BOM、LF / CRLF、普通权限及所有者 / 所属组；保存前后核对内容与可用属性，先上传同目录临时文件并读回校验，再通过 `posix-rename@openssh.com` 替换。保存要求服务端支持该扩展及 `fsync@openssh.com`，不支持则报错，绝不退回截断原文件。SFTP v3 无法可靠识别 inode、硬链接及所有 ACL / 扩展属性，因此保存前需确认「按普通文件保存」：不保留 ACL / 扩展属性，硬链接会分离；拒绝已检测到的符号链接路径和特殊权限。校验不是跨设备原子锁，也不是对恶意路径替换的沙箱，仍应避免 Agent 或其他设备同时修改同一文件。断线后保留草稿，可点「核对远端」只读确认；可能残留 `.agentgo-edit-*` 临时文件，不自动重放保存。最多保留 8 个编辑页，切工具、会话或折叠不清草稿；切文件、关闭或重新读取前确认放弃。草稿仅保留本次 App 运行，退出前请保存；不自动暂存或提交 Git。
- **文件下载**：在文件浏览器打开文件后点「下载」，通过独立 SFTP 连接接收完整原文件，再由系统文件选择器另存到手机；支持文本、二进制和空文件，不受预览上限影响。显示接收字节进度，可取消；折叠或切换文件不重置下载，切后台会取消仍在接收的任务。远端须支持 SFTP，手机需要足够的临时缓存和目标存储空间；暂不支持目录打包、批量下载或断点续传。
- **端口映射**：主界面右侧工具区 → 端口，显示当前 SSH 机器的规则；按机器保存本地（手机 → 远程）与远程（远程 → 手机）TCP 转发规则，手动启停。复用主机指纹与凭据，独立于会话和终端；默认仅监听 `127.0.0.1`，可选择允许外部访问。远端需允许 TCP 转发，远程对外监听还受 `GatewayPorts` 和防火墙限制。网络断开或 App 被系统结束后需重新启动映射；暂不支持 UDP、SOCKS 或自动重连。
- **应用外观**：设置中统一调整主题、界面缩放、文字大小和终端字体；字体资源随 App 离线提供。主界面支持双指捏合或张开整体缩放（80%–140%，API 15+）：文字、图标、控件与间距一起变化，分栏按缩放后的可用宽度重新排版，松手保存；设置页可按 5% 加减并恢复 100%。窗口缩放受系统显示大小上限约束，不支持的比例会提示错误。文字大小（12–20）仍可单独调整。终端区域的手势仅调整终端字号，显示提示并在松手后保存。终端字号范围为 8–22，可在终端内双指捏合或张开实时调整，松手后自动保存；设置页滑块同样可用。终端采用独立深色配色，留白、预览和全屏退出按钮不随 App 明暗主题切换；Vim 等程序的内部配色仍由程序自身决定。
- **插件**：设置页将自动命名放在「所有会话」，其余按「配置设备」中的本机或 SSH 机器分别管理。本机显示 Linux 与网络加速，SSH 机器显示网络加速、Web Access 和 Browser Use；详情沿用所选设备，返回列表和切换设备保留草稿。列表统一显示名称和状态，点开插件后查看配置、说明与失败原因，并在详情页重试。代理订阅可从本机复制到 SSH 机器，复制后独立保存和启停。Web Access / Browser Use 在所选 SSH 机器安装，手机助手也可通过 MCP Code Mode 调用。详见 [plugins/README.md](plugins/README.md)。
- **MCP**：App 能力通过内置 `agentgo` MCP 提供给本地 Codemode，复用同一份工具契约、原生权限和业务执行器；内部消息传输不监听网络端口。设置 → MCP 服务，按本机或 SSH 设备分别配置。本机支持 HTTP，配置与令牌在手机加密保存；SSH 支持 HTTP / stdio，写入该登录用户、当前运行环境的 `.pi/agent/mcp.json`。配置不跨设备复制，下一轮任务生效。切换设备保留草稿，保存与删除检查版本冲突。令牌和环境变量仅通过原生表单填写，不返回给 Agent。在 Codemode 中通过 `discover_tools({group:"mcp"})` 首次发现时连接；下一段脚本用 `tool_search` 查询参数并调用，不向模型追加独立工具。手机暂不运行 stdio 服务、不处理 MCP 浏览器 OAuth；远程 Pi 支持机器级 `mcp.json` 中的 HTTP / stdio，详情见远端说明。
- **AGENTS.md**：设置中编辑手机或 SSH 机器的 AGENTS.md。远程机器指令位于 `~/.pi/agent/AGENTS.md`，项目目录的 `AGENTS.md` 由 Pi 另行读取。保存检查版本冲突并保留未保存草稿。
- **任务卡片**：设置 → 任务卡片，选择“已置顶”或“最近会话”列表，再添加 2×2 / 2×4 桌面卡片。列表与主界面的分组、排序一致，包括已结束的会话；按可用高度显示可滚动的任务列表（最近会话最多 8 项，置顶卡片展示前 8 项并提供其余任务入口），点击标题打开对应分组，点击任务打开会话。长按卡片编辑可切换列表类型，不再配置单个 session。右上角刷新会在后台重新读取已连接会话的状态，不重连或重发任务；连接不可用、App 已结束时提示待同步，需要打开 App 恢复连接。普通回合结束仅显示“本轮已结束”，不推断任务成功。

凭据经 HUKS 加密保存；系统身份验证可复用 5 分钟，离开 App 超过 30 秒锁定凭据，不主动断开已有连接。首次连接和主机指纹变化需确认后才发送 SSH 凭据。卸载或清除应用数据会丢失本机凭据；当前不提供私钥文件导出、云同步、SSH Agent 转发或跳板机。

保存后的订阅链接/配置文本、模型 API Key / Token、SSH 密码/私钥/私钥口令，以及本机或 SSH MCP 的访问令牌与环境变量，可在对应详情中点击「查看已保存的…」，经系统身份验证后只读预览。查看与替换输入分开，不会回填编辑字段、制造未保存更改或把原值写进草稿。默认隐藏，离开页面、切后台、切换配置/设备或凭据库锁定后清除预览；单次最多预览 65,536 个字符，大内容明确标注截断，不提供明文复制或自动导出。身份验证沿用凭据库短期管理许可，折屏/调整宽度不重置仍在前台的预览。OAuth 登录的访问/刷新令牌不开放查看；只读预览不进入 Agent 工具结果、诊断或日志，公共配置查询继续脱敏。

最后一条用户消息可点击铅笔编辑；运行中需先停止。发送后在同一会话中从该消息之前的真实 Pi 上下文重新执行，替换当前轮回复；取消会恢复原输入草稿，发送未确认时保留编辑内容。历史消息仍可使用「分叉继续」创建独立会话。失败或中断后可点击「继续」保留已完成的上下文并处理剩余工作，或点击「重试」重新执行最后一条请求。手机后台暂停优先恢复同一 Durable 请求；文件修改、命令和外部操作不会因编辑或重试而自动撤销。

模型执行错误显示在所属聊天轮次中；历史错误默认收起，连接或初始化错误显示在输入区上方。错误旁的「一键反馈」将脱敏诊断作为错误事件提交到 PostHog 欧洲区，保持当前聊天、草稿和 SSH 会话，不打开设置或修改邮件草稿。仅在用户点击时发送，不启用自动埋点、录屏或用户画像。诊断包含应用、Pi、系统版本，以及本次运行的错误摘要、公开错误码、公开模型名和连接状态（内存最多保留 20 项、每次附带当前会话最近 5 项）。摘要只提取错误消息字段，移除请求内容、堆栈及响应中的其他字段，隐藏可识别的凭据、地址、邮箱和路径；不读取聊天记录、命令输出、邮件草稿、截图或设备唯一标识。每条反馈使用随机匿名标识；重复点击合并，失败后可重试，同一报告复用事件 UUID。未收到有效接收响应、超出服务额度或网络失败时不显示提交成功，HTTP 接收成功仍不代表运营方已经处理。按钮按错误记录显示「反馈中 / 已反馈」，发送失败保留重试入口。同一轮错误不会重复提交，不同轮次即使错误文案相同也独立计数。本机最多保留 200 条反馈回执（仅记录 ID 和时间，不保留错误正文），重启后恢复「已反馈」；回执写入失败会明确提示，当前运行期间仍禁止重复发送。传输层另在本次运行最多缓存 20 条请求，同一报告在 10 分钟内复用事件 UUID。上线前在 `entry/src/main/ets/features/settings/model/FeedbackConfig.ets` 配置欧洲区公开 Project token（`phc_`），不得填入 Personal API key；未配置时提示改用邮件反馈。真实事件需在 PostHog 后台确认入库。

设置 →「反馈与投诉」新增默认关闭的「允许自动发送错误日报」。显式开启后，仅收集 App 未处理 Promise、窗口/页面加载故障、系统崩溃/卡死事件的名称与时间，以及精选插件安装/激活失败的封闭错误码、阶段和平台；不读取系统日志、dump、聊天、命令、主机信息、凭据、截图或设备唯一标识，不改变平台原有崩溃处理。当天本地聚合，按 UTC 日保留当日及近 7 天，最多 20 个错误分组和 512 个本地去重回执；无错误不发送。次日前台有网络时，每个安装实例每天最多创建一份日报，新日报至少间隔 24 小时；离线不消耗重试，积压逐日发送而非一次清空。每份最多尝试 3 次，先原子保存 UUID、不可变内容、配额与重试预约再联网，重试复用同一 UUID；这不是跨设备按账号限流或恰好一次送达的保证。关闭清理采集与待发数据，保留已用配额；本地文件损坏或保存失败时阻止发送并保留原文件。

日报只发送一个 `agentgo_daily_diagnostics` 自定义事件到 PostHog 欧洲区，不发送多条 `$exception` 或伪造异常链，不建立用户画像。包含封闭技术字段、发生次数和首末时间、版本、产品及源码 SHA-256 指纹（生成版本文件自身不计入），不带持续安装标识。历史系统事件无法确定构建时标为 `unknown`。它使用 Product Analytics 事件额度，不自动创建每个错误对应的 Error Tracking issue；手动反馈渠道和额度独立。公开 Project token 与客户端配额不能防止恶意发送，上线仍需运营者在 PostHog 设置相应产品的预算限制、告警及服务端接收保护，并确认实际入库；本改动不修改后台设置。

设置 →「反馈与投诉」继续通过邮件记录问题、投诉举报、个人信息请求或安全问题；手机 Agent 的 `prepare_feedback` 仅保存并打开手动反馈草稿。用户可补充描述、联系方式和截图，并查看、重新收集或移除诊断。草稿保存在本机，点击「打开邮件并填写」后，系统邮件面板接收描述、保留的诊断摘要和主动选择的截图，由用户核对后发送至公开支持邮箱。打开、取消或发送失败均不清除草稿，App 不将打开邮件当作已送达。没有可用邮件应用时，可复制内容和邮箱后自行发送，截图需手动添加。退出应用后未写入邮件草稿的手动诊断摘要不保留；授权的自动日报使用独立有界存储，仍不读取崩溃日志原文。处理流程通过官网公开，实际收件、回复和处置记录由运营者维护。

远程任务可在手机断开后继续执行，本地任务能否持续在后台运行取决于系统。远程运行包支持 macOS ARM64 和 Linux x64，自动安装与升级遵循版本校验及空闲切换规则，详见 [远端服务说明](packages/remote/README.md)和 [JSONL 协议](packages/remote/protocol.md)。

在设置 → 任务卡片中添加和管理桌面卡片。桌面卡片展示最近同步的任务元数据与更新时间，不保存对话正文、命令参数、输出或凭据。断线或运行状态超过 60 秒未更新时，在下一次刷新中显示待同步，不推断远端任务已完成。应用进程停止后，卡片按系统刷新时机读取缓存；当前没有推送网关，不能承诺 App 结束后的实时更新。

### 本机 Linux（内置插件）

默认启用，在「设置 → 插件 → 本机 Linux」可关闭或提前准备环境。首次执行命令下载固定版本 Linux 内核与 Alpine 基础磁盘（共约 61.6 MB），校验 SHA-256 后启动；Git、Python、Node、Bash 等在虚拟机内通过 `apk add git python3 nodejs npm bash` 按需安装，不随 HAP 打包。需要 ARM64 手机；App 的最低安装版本保持不变（真机验证为 API 26）。

内核与基础磁盘下载复用 App 代理插件和断点续传；修改代理配置后重试会使用当前配置。Linux 内的 `apk`、Git、pip、npm 使用虚拟机网络，目前不会自动继承 App 代理设置。

原生 QEMU 只使用 TCI 解释执行，不启用 JIT/KVM；原生工作线程运行 1 核、512 MiB 内存的虚拟机。TCI 及网络库约 33.6 MB，实际 HAP 增量随压缩和工具链变化。适合 Shell、文件处理和小型脚本，安装依赖及大型编译可能较慢。网络使用用户态 NAT，不开放入站端口。模型凭据由 App 持有，不传入 Linux；仅共享手机工作区，不共享 App 的凭据和会话存储。

手机全局会话通过现有 Pi Durable / Code Mode 调用 `local_exec`、`list_local_jobs`、`read_local_job`、`cancel_local_job`。命令立即返回任务 ID，最多同时 4 个，单条限时 1–3600 秒，保存前 1 MiB 合并输出并可按字节分页；超出部分丢弃但仍排空管道。运行中可继续查询、取消；完成、取消或超时时一并停止命令进程组内的子进程，长驻服务应以前台命令提交。提交结果不明确时查询原 ID，禁止自动重跑；重启 App 后未确认完成的命令标记为中断。这里使用 Durable 的应用工具适配器，未替换为 Pi 自带的 Node ExecutionEnv。

所有手机会话共享持久 Linux 系统与 `/workspace`；文件、Git、终端和 Agent 工具操作同一份文件。它是设备级环境，不提供会话之间的文件隔离。归档只改变会话显示位置，不删除工作文件、软件或命令记录；有活动本机命令时须先结束或停止。删除会话会清理 App 的命令记录，工作区和 Linux 磁盘仍保留。关闭插件或失去后台执行额度时暂停虚拟机，回到 App 并启用后继续；系统结束 App 会同时结束虚拟机。每个 App 进程只初始化一次 QEMU；在 Linux 内关机后需重启 App 才能重新启动。手机不支持系统原生子进程接口，因此采用与 HiSH 相同的进程内工作线程；QEMU 的原生故障可能影响 App，尚不提供独立进程级故障隔离。

本机交互终端最多同时 8 个，通过独立 VirtIO TTY 传输实时输出，支持 Ctrl-C、交互输入和窗口尺寸变化。切换会话、收起工具区或折叠屏幕不会关闭终端；关闭标签会停止该终端会话中的进程，App 结束后需要重新连接，历史输出仅在内存中保留。Git/Diff 使用文件浏览器当前目录定位仓库；先进入仓库目录，再打开 Git 或 Diff，外部命令完成后可点击刷新。Git 安装前会显示安装提示。共享目录的 Git 信任范围限定为 `/workspace` 及其子目录。本机暂不提供 SSH 端口转发面板。

工作区 UI、控制器和 Git 命令服务由本机与 SSH 共用，后端分别适配原生文件、Linux 命令/TTY 与 SSH/SFTP；终端生命周期由 `core/workspace/TerminalRuntime.ets` 分派管理。代码按命令状态与持久化、镜像/虚拟机、原生控制桥、插件 UI 分层，位于 `entry/src/main/ets/core/linux/` 和 `entry/src/main/cpp/linux/`。镜像清单为 `rawfile/linux-runtime.json`；原生固定源码、校验值和构建命令见 `scripts/linux-native-lock.json`、`scripts/prepare-linux-native.mjs`。启动诊断在 App 私有目录 `files/linux/boot.log`，Linux 控制台日志在 `files/linux/console.log`；启动器不记录模型凭据。第三方来源和许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md#local-linux-sandbox)。

## 独立 Worktree 与自动合入

远程项目的新空白会话可以点击输入框上方“设备、项目、Git”右侧的 Worktree 复选项，打开设置并创建独立工作区。创建成功后显示勾选状态，再次点击可查看设置。工作区从当前分支的已提交版本创建，不复制原目录未提交的文件；同项目的其他会话可继续并行工作。文件、终端和 Diff 随当前会话使用独立目录，项目归属不变。普通目录须先查看文件及忽略规则，明确选择文件并确认首次 Git 提交，然后创建 Worktree。

默认开启“任务完成后自动合入”。Pi 必须明确声明编码任务完成并给出可重复的验证命令；普通回答结束不会触发合入。远端按目标仓库和分支串行合入，纳入最新目标分支后重新验证；冲突或验证失败由当前 Pi 会话最多修复两轮。目标目录有未提交修改或 AgentGo 任务仍在使用时等待，最长 15 分钟；无法自动解决时保留成果并显示“待处理”。可在 Worktree 设置中关闭自动合入、确认合入或重新验证。手机断线不终止远端处理。

合入生成一个新提交，不自动推送或部署。“撤销上次合入”通过新的反向提交和再次验证保留后续工作。归档保留工作区；删除会话前检查未合入及未保存的成果，安全移除目录后保留 Git 分支供恢复。首版仅支持远程项目，包含子模块的仓库不自动合入；独立 Worktree 会话暂不支持从历史消息分出会话。外部终端不在 AgentGo 的任务预约范围内，合入仍会检查目标分支、状态并使用 Git 的快进保护。

## 使用 AgentGo 开发鸿蒙应用

在自己的鸿蒙项目会话中，从 Skills 入口选择英文 Skill `harmonyos-remote-development`，或输入 `/skill:harmonyos-remote-development` 并附上需求。它面向用户创建或修改自己的应用，覆盖远程 SDK 准备、构建签名、反向端口映射、HDC 安装和真机检查；工具链版本、包名、构建目标与签名均从用户所选项目确定。

Skill 随远程组件分发，模型默认只看到名称与描述，调用时展开正文，环境准备和设备连接参考按需读取。项目同名 Skill 优先于机器级，机器级优先于内置版本；全局助手当前不加载远程 Skills。

## 界面语言

在「设置 → 通用设置 → 语言」中选择「跟随系统」「简体中文」或「English」。默认跟随系统，未提供对应翻译的语言使用英文资源。切换语言只刷新界面文案，不重建工作台、断开 SSH 或清空输入草稿；返回前台时重新核对系统语言。桌面任务卡在下次刷新时同步应用语言。用户消息、模型回复、手动命名、文件内容和终端输出保留原文；界面语言不改变原有离线中文语音识别能力。

文案使用 `entry/src/main/resources/{base,en_US,zh_CN}/element/` 下的原生资源，按功能分文件；`base` 和 `en_US` 为英文，`zh_CN` 为简体中文。ArkUI 直接显示的文字优先用 `$r()`；需要字符串的服务/模型使用 `shared/i18n/Localization`，在显示时读取，避免模块加载时缓存译文。组件中的字符串格式化需读取 `appLanguageRevision`；业务分支使用稳定状态标识，不比较翻译后的文字。数量变化使用复数资源，动态内容使用完整句子和位置占位符。

`node scripts/check-localization.mjs` 检查资源键、占位符、资源引用和未提取的中文；构建会自动运行该检查。新增语言需补齐资源、语言选项及目录检查，并验证窄屏/宽屏、大字体、运行中任务和未保存编辑场景。

## 开发与构建

目标 HarmonyOS 26 / API 26，最低 API 12；当前原生构建支持 arm64-v8a。开发环境需要 macOS、支持 API 26 的 DevEco Studio 或 Command Line Tools（26.0.0.x 任一包含 API 26 SDK 的版本，例如 26.0.0.821 / 26.0.0.851）、Node 22.21+、npm 11+、make / Perl / clang，以及 Go 1.26+（首次构建 Mihomo 工具链），cmake / ninja / meson / pkg-config / Python 3（构建本机 Linux TCI）。命令行工具无需安装 IDE，另需 JDK 21；设置 `DEVECO_CLI_CLT_PATH` 为解压根目录、`JAVA_HOME` 为 JDK 目录。脚本也会扫描本机 `~/Library/Caches/AgentGo/toolchains/26.0.0.*/command-line-tools` 并选用最高版本，把选定 SDK 传递给 SSH 与 Mihomo 的 Native 构建。

1. 将 `build-profile.example.json5` 复制为 `build-profile.json5`，执行 `ohpm install --all` 安装项目依赖。稳定版按本机证书配置签名；Dev 可使用下方命令行签名流程，也可在 DevEco Studio 配置。签名材料与构建缓存不提交。
2. 在仓库根目录准备手机和远程运行组件，再构建完整安装包：

```sh
npm ci --prefix packages/mobile-agent
node scripts/prepare-agent-runtime.mjs
node scripts/build-hap.mjs
```

签名产物：`entry/build/default/outputs/default/entry-default-signed.hap`。

首次准备会联网下载并校验固定版本依赖，后续复用缓存。远端压缩包生成在 `.agent-runtime-cache/releases/`，HAP 只包含固定版本、大小、SHA-256 和下载源清单，不再内置两套远端环境；手机 Mihomo 库仍随 HAP 打包。服务器优先用系统 curl 下载，或使用带 timeout 的 wget；失败后由手机通过已配置的网络代理下载到磁盘缓存，再经 SSH 分块上传。手机缓存上限目标为 512 MiB，正在使用的包不被清理，下载和上传都可续传；最终校验通过后才解压。握手同时核对版本号和完整运行包 SHA-256；同版本重新构建也会在远端空闲时切换到新进程，运行中的任务不会被强制结束。远端运行包自带 Node、Pi 和插件，无需在服务器执行 npm 安装。自定义工具链位置使用 `DEVECO_STUDIO_HOME` / `OHOS_NDK_HOME`。

本地 Dev 构建产生新的运行包时，需要先使清单中的固定下载地址可用：运行 `npm ci --prefix scripts/ci --ignore-scripts`，再执行 `node scripts/ci/publish-runtime.mjs --local`。此命令使用已登录 gh 的凭据或显式提供的 `RUNTIME_GITHUB_TOKEN`，并要求通过环境变量提供 `CNB_RELEASE_TOKEN`；同时更新 CNB 和 GitHub 的 Dev 运行包，完成匿名下载校验后清理旧附件。只发布独立的公开运行包，不发布 HAP、不把凭据写入文件。确认发布成功后构建 HAP；首次部署需要联网，已安装匹配版本的机器可以直接复用。精选 Web Access / Browser Use 的依赖在所选 SSH 机器按需下载；依赖清单随 App 固定发布，已安装插件按内容指纹自动对齐，详见 [plugins/README.md](plugins/README.md#bundled-plugin-updates)。

完整构建检查终端、Markdown 和远程运行包的源码与产物摘要；缺失或陈旧会报错。`node scripts/build-hap.mjs --compile-only` 只用于编译检查，其产物不代表远程 Agent 已可用。

### 在手机上开发 AgentGo

`default` 产品仍为 `com.nervlet.agentgo`；`dev` 产品为 `com.nervlet.agentgo.dev`，桌面显示 **AgentGo Dev**，可与稳定版共存。两者复用源码，本地数据和凭据独立；Dev 使用独立华为 APP ID 和沙盒 IAP；正式版使用生产 IAP。两套购买记录与权益缓存不互通。已有 `build-profile.json5` 需要从示例补入 `dev` 产品及 `entry@dev` 关联，保留原签名配置。

正式版使用远程 `~/.agentgo/remote`，Dev 使用 `~/.agentgo-dev/remote`，分别保存运行组件、会话、插件设置和后台任务，并连接各自的守护进程。机器级指令、Skills 和快捷命令在正式版使用 `~/.pi/agent`，Dev 使用 `~/.agentgo-dev/.pi/agent`；Dev 不自动复制正式版历史或凭据。项目目录里的 `AGENTS.md`、`.pi` 和源码仍属于所选项目，两个 Agent 并行修改时应使用不同 Git worktree。

用稳定版连接构建机器，在右侧「端口」新增 **远程** 映射：远程监听 `127.0.0.1:13379`，手机侧目标填写开发者选项当前显示的无线调试 IP 和端口，保持「允许外部访问」关闭。无线调试地址变化后需更新规则；首次 HDC 连接需在手机确认构建机器的授权。

```sh
# 在构建机器执行；命令行工具环境变量应已设置。
npm ci --prefix packages/mobile-agent
node scripts/prepare-agent-runtime.mjs
node scripts/build-hap.mjs --product dev
node scripts/dev-device.mjs --target 127.0.0.1:13379 connect
node scripts/dev-device.mjs --target 127.0.0.1:13379 install entry/build/dev/outputs/dev/entry-dev-signed.hap
node scripts/dev-device.mjs --target 127.0.0.1:13379 start
node scripts/dev-device.mjs --target 127.0.0.1:13379 logs
```

Dev 使用华为官方 Hvigor 签名流程：在被 Git 忽略的 `build-profile.json5` 中为 `dev` 产品设置独立的 `signingConfig`，配置 `storeFile`、`keyAlias`、`storePassword`、`keyPassword`、`certpath` 和 `profile`。调试证书可以复用，但必须在 AGC 为 `com.nervlet.agentgo.dev` 和测试设备单独创建 Profile；构建前会校验其包名与调试类型。本机签名材料统一放在仓库根目录的 `.signing/`（已被 Git 忽略），目录权限 `0700`、文件权限 `0600`。迁移 DevEco 加密密码配置时，需要一并保留 keystore 旁的 `material` 目录；不要把密钥、密码或该目录提交到 Git。配置好后，`build-hap.mjs --product dev` 会直接生成 `entry-dev-signed.hap`；未配置签名时只生成未签名包，无法真机安装。安装脚本检查包内身份，只接受 Dev 的 entry 调试包。

此流程由远程 SDK 编译、手机运行验证。安装期间保持稳定版在前台并避免自动锁屏；锁屏、稳定版被系统结束或 SSH 断开都可能中断调试转发，需要重新启动规则并连接 HDC。暂不保证后台持续运行或安装包断点续传。两版即使本地数据独立，连接同一个远程项目时仍会访问同一份代码，开发任务应使用专用 Git 分支。

### GitHub Actions 发布

工作流：`.github/workflows/harmony-release.yml`，使用 GitHub 托管的 macOS 15 ARM64 runner，无需本机常驻 runner 或 DevEco GUI。macOS 构建分钟与缓存按 GitHub 套餐计费。

| 触发方式 | 产物与发布行为 |
| --- | --- |
| 推送 commit 到 `main`，或 Actions → HarmonyOS release → Run workflow（默认分支） | 构建 `com.nervlet.agentgo.dev` 调试包；更新同一个 `prerelease` tag / pre-release，不设为正式 Latest |
| 推送 `v1.2.3` 形式的 tag | 构建 `com.nervlet.agentgo` release 包并发布对应版本；已发布版本拒绝覆盖，需使用新版本 tag |
| 其他分支 commit、PR、其他 tag | 不触发签名构建 |

仅接受 `vMAJOR.MINOR.PATCH`，不接受 RC / beta tag。版本号在 CI checkout 中按 tag 设置，不回写仓库；正式版 `versionCode = major × 1000000 + minor × 1000 + patch`，各段小于 1000，排除 `0.0.0`。Dev 使用 `源码版本-dev.RUN_NUMBER`，沿用源码的 `versionCode` 供调试重装，不人为抬高版本码阻碍切回本地 Dev 构建；相互覆盖仍须签名匹配。正式版不得倒退已分发包的版本码。

**首次配置（仓库 Settings）：**

1. Actions Variables 设置 `HARMONY_CLT_URL` 和 `HARMONY_CLT_SHA256`：前者是 macOS ARM64 Command Line Tools 26 压缩包的完整 HTTPS 地址（需包含 API 26 SDK，不能填登录页；镜像分片以 `.aa` 结尾时脚本会同时下载同名 `.ab` 并合并），后者是合并后整包的 64 位小写 SHA-256。当前 CI 使用社区镜像 `ErBWs/ohos-sdk` 的 26.0.0.821：地址 `https://github.com/ErBWs/ohos-sdk/releases/download/26.0.0.821/ohos-sdk-mac-arm64.zip.aa`，摘要 `d53802c52d3d0a6a0836333c9e8f2bb73d9f6753d1658185539e2659c46df1ad`；官方源 26.0.0.851 需要账号登录后取签名直链，摘要为 `4c7f0eabd5c96a5a54f5e892c1cf8cf580154d6100d0d1fa6be23e189e33b771`。镜像升级时同步更新地址与摘要；下载前自行确认 SDK 使用条款，不要在变量或 URL 中加入账号凭据。缓存恢复后仍重新校验摘要。
2. 创建 `harmony-dev`、`harmony-release` 两个 Environments，各自设置 Secret **`HARMONY_SIGNING_BUNDLE`**。Dev 必须是 `com.nervlet.agentgo.dev` 的 debug Profile；正式版必须是 `com.nervlet.agentgo` 的 release Profile，证书与私钥匹配且未过期。正式发布不能复用调试 Profile。
3. 限制 Dev 环境仅允许默认分支、正式环境仅允许 `v*` tag；保护默认分支和版本 tag，仅允许可信维护者发布。可为正式环境设置审核人。签名任务不运行 PR 代码；不要给不可信分支配置签名授权。
4. 允许工作流的发布 job 使用 `contents: write`；构建 job 只有读取权限。预留 `prerelease` tag，不要手工占用或锁定它；滚动 pre-release 不能启用不可变 Release 限制。正式版工作流本身不会移动 tag 或覆盖已发布版本。
5. 公开运行包仓库为 `Nervlet/AgentGo-runtime`，与私有应用源码仓库分开，初始化 `main` 分支。创建仅限该仓库、Contents 读写的 fine-grained PAT，存入应用仓库的 Actions Secret `RUNTIME_GITHUB_TOKEN`；不要使用客户端下载凭据或公开主仓库。Dev 运行包覆盖同一个 `prerelease` Release，正式运行包按 `vMAJOR.MINOR.PATCH` 发布并永久保留；正式版拒绝覆盖。预留运行包仓库的 `prerelease` tag，不要启用不可变 Release 限制。
6. 国内运行包仓库为 `https://cnb.cool/Nervlet.AgentGo/remote-runtime`，保持公开并初始化 README。仅授权该仓库 Release 读写的令牌存入 `CNB_RELEASE_TOKEN`。Dev 和正式版均优先尝试 CNB，失败后尝试 GitHub 的同一内容。Dev 在两个仓库均滚动更新 `prerelease`；正式版按 `vMAJOR.MINOR.PATCH` 永久保留。发布先校验 GitHub 备份，再发布并匿名下载校验 CNB 镜像，最后才发布 HAP。

签名 bundle 包含加密口令、keystore、证书、Profile 及 keystore 旁的 `material/`，**拥有完整签名能力，必须作为 Secret 保管**，不能只迁移加密口令字符串。先在本机安装 CI 辅助依赖，再从有效的 Hvigor 配置导出，不会修改原配置：

```sh
npm ci --prefix scripts/ci --ignore-scripts
umask 077
secret_dir="$(mktemp -d)"
node scripts/ci/signing.mjs pack dev "$secret_dir/dev.json" .signing/build-profile.json5
gh secret set HARMONY_SIGNING_BUNDLE --env harmony-dev < "$secret_dir/dev.json"
# 两种产品均可使用 .signing/build-profile.json5 中的独立 Hvigor 配置。
# 其中 default 产品须指向 release 签名配置；相对签名路径以此文件所在目录解析。
node scripts/ci/signing.mjs pack default "$secret_dir/release.json" .signing/build-profile.json5
gh secret set HARMONY_SIGNING_BUNDLE --env harmony-release < "$secret_dir/release.json"
rm -rf "$secret_dir"
```

导出文件不得放在仓库内；工具拒绝已有目标、缺失的密码 material、错误 Profile、明文密码和超出 GitHub Secret 大小上限的 bundle。暂支持 `SHA256withECDSA`。不要将导出内容粘贴到聊天或日志；若导出/上传失败，也应删除临时文件。

流水线运行客户端、Markdown、插件和会员回归及生成资源检查，准备完整远端运行包后编译签名；远端 SDK/socket 和 E2E 测试仍需另行运行。上传前使用官方工具验签，核对包名、debug/release、版本及嵌入 Profile。HAP 发布产物为 HAP、SHA-256 和构建来源 JSON；另有独立的公开运行包及清单，包含远端源码和第三方依赖，不包含手机签名材料或凭据；签名目录在临时位置恢复，始终清理，不进入缓存或 artifact。新文件上传完成且发布成功后才删除旧的 CI 产物；上传失败保留上一版，发布 API 状态不明确时保留所有文件供核对/重试。GitHub artifact 保留 7 天，Release 产物不依赖此期限。

Dev 运行包的附件名包含内容摘要，发布先上传并校验新文件；CI 在 HAP 发布成功后才清理 CNB 和 GitHub 滚动 Release 中的旧附件，失败时保留上一版。`--local` 发布成功后立即清理旧附件，因此旧 Dev App 在新机器上首次部署前需要更新 App，已安装的匹配运行包和手机缓存仍可复用。本地发布与 CI 共用同一个预览版，请勿同时发布。历史 `runtime-<SHA256>` Release 不在自动清理范围内。GitHub 和 CNB 的正式版本及附件均不自动删除；容量不足时应扩容或人工处理其他数据，不能通过删除正式版本腾出空间。CNB 仓库初始化只建立 Git 分支，首个 Dev 或正式版本完成上传和匿名下载校验后才算下载渠道可用。

工作流合入默认分支后才会显示手动入口。推送版本示例：`git tag v1.2.3 && git push origin v1.2.3`。发布到 GitHub 不等于 AppGallery 上架或可直接点击安装；Dev 包仅供 Profile 授权设备使用，HAP 含有公开证书和嵌入授权信息，不应把调试分发当作通用正式分发。首次云端构建和真机安装需分别验证。

## 账号与会员接入

设置 →「账号与会员」直接使用华为 IAP Kit 查询商品、购买、恢复购买和管理订阅，**无需部署 AgentGo 会员服务器、数据库、通知地址或商户私钥**。Account Kit 仅静默读取当前系统华为账号的 OpenID，用于隔离本机权益缓存；不请求 ID Token，不创建 AgentGo 登录会话。

正式版与 Dev 的 `membership.json` 均为 `enabled: true`。`default` 使用 `entry/src/main/resources/rawfile/membership.json`，包名 `com.nervlet.agentgo`、APP ID `6917617062727057041`、`sandboxOnly: false`；`dev` 使用 `entry/src/dev/resources/rawfile/membership.json`，包名 `com.nervlet.agentgo.dev`、APP ID `6917617551919101833`、`sandboxOnly: true`。Hvigor 按所选产品从该配置注入 `app_id` / `client_id`，本地脚本同时核对签名 Profile 的包名、APP ID 与 IAP 能力；环境错配会阻止构建。Dev 仅允许 debug 模式和调试签名，不能发起真实扣费。生产配置本身不代表华为正式服务及商品已激活，后台开通、审核完成后才可正式收费。

启用会员后，新 Agent 请求、Agent 远程命令 / 委派以及新终端连接校验会员；可先领取本机 7 天试用。历史查看、停止操作和已接受的任务恢复保持可用，不中断已有连接。会员不含第三方模型 API 费用。

| 权益 | 华为商品类型 | 周期 |
| --- | --- | --- |
| 本机免费试用 | 不经过支付 | 手动领取后 7 × 24 小时，到期不扣费；记录保存在本机，卸载或清除数据后可能重新领取，不承诺每账号仅一次 |
| 单月会员 | 非续期订阅（3） | 自购买日起一个自然月，月末日期向次月最后一天对齐，不自动续费 |
| 连续包月 | 自动续期订阅（2） | 以华为返回的有效期为准 |
| 连续包年 | 自动续期订阅（2） | 以华为返回的有效期为准 |

启用顺序：

1. 在 AGC 分别为 `com.nervlet.agentgo` 与 `com.nervlet.agentgo.dev` 配置账号及数字商品服务，并在项目设置 → 开放能力管理中启用、保存「应用内购买服务」。更新并重新下载调试 Profile，确认其中包含 `com.huawei.service.iap` 能力，再用新 Profile 构建签名；仅完成商户服务开通不会更新已有签名文件。配置实际签名指纹和沙盒测试账号。创建三个商品；包月 / 包年放入**同一订阅组、相同等级**，周期分别为月 / 年。上架价格在 AGC 配置，购买页以华为查询返回的本地化价格为准。
2. 分别把 APP ID、包名、订阅组 ID、三个真实商品 ID 写入两套 `membership.json` 的 `appId`、`packageName`、`groupId`、`monthProductId`、`monthlyProductId`、`annualProductId`。`entry/hvigorfile.ts` 按所选产品将 APP ID 注入 `module.json` 的 `app_id` / `client_id`。构建会核对签名 Profile，并从最终 HAP 再次读取配置，阻止资源覆盖顺序错误或旧配置进入安装包。Dev 资源目录必须排在 main 之前。最低 API 12 保持不变；API 14 以下无法购买非续期商品。
3. 正式收费前配置真实隐私政策和会员协议 HTTPS 地址，协议须说明本机试用、价格、自动续费周期和取消方式。沙盒联调使用 `sandboxOnly: true` 和 HarmonyOS 6.1 / API 23 以上设备（`isSandboxActivated` 的最低版本）；旧系统会拒绝沙盒操作。不需要填写任何会员 API 地址。Dev 的 debug 沙盒可在协议地址未准备时测试真实沙盒商品，页面明确显示不会真实扣费；商品未配置或未查询成功时禁止购买，仍可验证本机试用。release 或非沙盒构建仍要求完整配置及正式协议。Dev 沙盒使用独立包名及其调试 Profile；生产包在支持环境查询的设备上会拒绝沙盒，避免购买后回执环境不匹配。
4. 验证真机沙盒购买、恢复、取消续费、退款、切换账号 / 套餐、离线重启、到期和折叠布局后再开放收费。正式发行使用带 IAP 能力的发布 Profile、审核通过的商品和 `sandboxOnly: false`，运行 `node scripts/build-hap.mjs --product default --build-mode release`；Dev 使用 `node scripts/build-hap.mjs --product dev`。调试编译通过不代表已经生成正式签名包，CI 的签名材料也需同步更新 Profile；沙盒权益不会作为正式会员缓存使用。

购买、恢复与刷新都直接读取华为签名回执。客户端固定信任[官方 Huawei CBG Root CA G2](https://pki.consumer.huawei.com/ca/cer/RootCaG2Ecdsa.cer)，校验证书链、有效期、IAP 叶证书 OID 和 ES256 签名，以及应用、包名（订阅）、环境和商品；仅解码 JWT 不会授予权益。随包公有根证书 `huawei-iap-root.cer` 的 SHA-256 为 `df21a3c09f7954579305f85c64f80cad86f79853ee3a887c1dec95d218df3a37`，来源及验证要求见[华为验签说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/iap-verifying-signature)。应用不包含商户私钥。

恢复购买会完整查询当前账号的有效订阅和非续期历史订单，先验证全部返回页，再以 HUKS 加密持久化权益，最后调用客户端 `finishPurchase` 确认发货。失败可重试，重复恢复不会增加时长；取消续费保留已付费周期，已退款 / 撤销 / 到期的订单不授予权益。未完成的部分查询不会覆盖已有离线授权或发货。

启动恢复本机缓存；回到前台静默核对华为账号，账号切换或退出后清除旧账号的付费权益。付费状态正常每 24 小时向华为刷新，前台每 5 分钟检查到期和刷新需求，失败至少间隔 5 分钟重试；购买、手动恢复和刷新即时核验。离线付费授权最长 72 小时且不超过实际到期时间，重启不会延长；本机试用完整持续 7 天。检测到时间回拨会阻止使用，需恢复正确时间。离线或身份服务不可达时无法即时发现退款 / 账号变更，重新联网核验后更新；纯客户端方案也无法防止被修改过的客户端绕过检查。

本地回归使用华为 API 替身与真实 ES256 / 证书链测试，不能替代 HarmonyOS 真机支付验收。仓库保留 AGC 三款商品草稿和订阅组配置，隐私政策和会员协议已配置为官网 HTTPS 页面；两套会员入口已按环境启用，协议发布不代表真实收费已经开通。2026-10-10 曾使用稳定包名的临时沙盒配置在真机完成三款商品价格查询、连续包月沙盒购买、订单验签、确认发货、恢复购买、取消续费后的状态同步及联网重启后的权益保留，华为收银台明确提示不产生扣费。此前的 `1001860002` 已通过启用 IAP 能力并更新签名 Profile 排除；联调同时修复空购买列表处理、公钥跨模块传递导致的原生崩溃及价格查询后的列表刷新。单月与包年实际购买、退款、切换账号 / 套餐、离线重启、到期及折叠布局仍需真机验收，尚未开放正式收费。

2026-10-11 已分别构建正式版 release 与 Dev debug 签名包，并通过华为官方验签及包内支付配置检查。Dev 已在真机安装并查询到三款独立沙盒商品，尚未完成 Dev 包名下的购买验收。正式版后台仍显示沙盒环境，《华为数字商品及联运服务协议》待签署，正式服务激活及商品审核尚未完成；生产包未安装或进行真实扣费验证。

## 修改入口

| 修改内容 | 源码位置与操作 |
| --- | --- |
| 页面、原生交互 | `entry/src/main/ets/`，修改后构建 HAP |
| SSH / 凭据 Native 实现 | `entry/src/main/cpp/` |
| 手机 Pi | `packages/mobile-agent/`；HAP 构建自动重建 |
| 远程 Pi / 内置插件 / Skills | `packages/remote/src/`、`plugins/packages/`、`packages/remote/skills/`；重跑 `prepare-agent-runtime.mjs` |
| 终端网页 | `packages/web-terminal/`；运行 `npm ci --prefix packages/web-terminal`、`npm run build --prefix packages/web-terminal` |
| Markdown 解析器 | `packages/chat-markdown/`；运行 `npm ci --prefix packages/chat-markdown`、`npm run build --prefix packages/chat-markdown` |
| 应用工具契约 | `packages/application/capabilities.json`；运行 `node scripts/sync-application-capabilities.mjs` |
| 模型目录 | 锁定 Pi 依赖更新后运行 `node scripts/sync-agent-providers.mjs` |
| 本机试用、订阅 | `entry/src/main/ets/core/membership/`、`app/MembershipRuntime.ets`、`resources/rawfile/membership.json` |

生成的模型目录、工具定义、Markdown 解析器和离线网页应通过对应脚本更新，不手工修改。工作台仅支持 v5；手机 Agent 的模型上下文与执行状态保存在每个会话独立的 Durable SQLite 数据库中，数据库 schema 由 Pi 管理。账号引用与模型选择在 Pi 同一事务保存，密钥仍由原生层管理；打开会话通过 Pi 只读接口读取模型设置和最近一页历史，不启动模型或工具；正文按页加载（每页最多 40 个可见条目，并按内容大小提前分段），目录覆盖整个会话，运行时只发送变化的历史条目。工作台仅缓存最近 40 条已加载消息用于首屏显示，完整历史由 Pi 保存。App JSON 仅保留会话标识、待恢复请求、原生操作回执、待确认停止和数据库初始化标记，不另设会话存储版本号或保存重复快照；远端通信与控制记录为 v3，项目历史仍为 Pi 原生 JSONL。手机 Pi/Durable 与远端 Pi SDK 均固定 1.3.0。手机记录字段无效或已初始化的执行数据库缺失时会阻止继续执行，原文件保留，不自动重建或覆盖；没有旧格式迁移；尚未在 Pi 保存账号引用的会话需重新选择模型服务，已有 Pi 历史保留。Dev 与正式包数据隔离。远端 Durable、多端会话同步和长任务管理入口尚未接入。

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

UI 与手机 Agent CodeMode 共用 `core/application/` 的领域服务：连接配置由 `ApplicationHosts` 处理，项目和会话管理由 `ApplicationManagement` 处理，历史、排队和继续任务由 `ApplicationSessions` 处理，终端、端口映射、远端文件和 Git 操作由 `ApplicationWorkspace` 处理，编辑和分叉由 `ApplicationForks` 处理，账号、凭据及外观由 `ApplicationConfiguration` 处理，插件和 MCP 配置由 `ApplicationIntegrations` 处理。`ApplicationService` 仅校验工具参数并转交领域服务，`ApplicationRuntime` 组装原生依赖；新增业务操作应先实现共享服务，再接 UI 和工具入口。

`packages/application/capabilities.json` 同时登记工具、所属处理器和 UI 操作的对应关系。不能直接由工具执行的原生交互与纯展示操作需注明原因；账号登录、秘密输入、系统授权及分叉发送仍通过原生交互完成。生成脚本同步 ArkTS 定义和 Pi 工具目录，客户端测试检查工具分派、UI 映射及交互例外，防止声明与实现分离。现有连接、账号、插件和 MCP 的修改使用修订号检测过期表单；SSH 密钥、密码及访问令牌不进入工具参数或返回值。

应用提供的模型提示词、系统指令、工具说明和参数说明统一使用英文。界面保持本地化，用户输入、自定义机器指令和外部工具内容保留原文；回答及自动标题遵循用户任务的语言。

## 测试

```sh
node scripts/test.mjs
```

统一运行客户端、手机 Pi、远端、Markdown、插件和本地进程 E2E 测试；可选择 `client`、`remote`、`markdown`、`plugins`、`membership`、`e2e` 子集。依赖准备、环境变量及验收范围见 [tests/README.md](tests/README.md)，真实 SSH 探针见 [tests/ssh/README.md](tests/ssh/README.md)。逻辑测试不替代原生编译与真机宽窄屏、键盘及后台恢复验证。

第三方来源与许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
