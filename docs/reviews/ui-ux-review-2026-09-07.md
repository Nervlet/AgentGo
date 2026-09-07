# Nervlet UI / UX 走查与修改建议

日期：2026-09-07。范围：当前原生 App 的首次进入、连接认证、凭据、项目与会话、工具与终端、返回导航、折叠适配。

本轮只评审，没有修改应用代码、连接或凭据。当前 HDC 连接超时，执行工具也未能建立可用的真机走查通道，因此以下事实来自当前源码；没有将代码推断写成新增的真机复现结果。上一轮已验证的四个常驻工具入口、隐藏恢复和删除取消流程可作为基础，但不代表本轮覆盖了所有设备状态。

## 总体判断

现有页面已经具备基本结构，主要障碍集中在三处：连接流程尚未串起来，导航会改变用户的工作位置，编辑和删除的影响范围不够符合预期。继续单独压缩 padding 的收益小于先解决这些问题。

保留现有方向：中性配色、紧凑且可触达的按钮、设置左窄右宽、终端/Git 图/Diff/文件浏览四项常驻、终端内部多会话、布局变化不改变 SSH 生命周期。

优先级：P1 为下一轮优先处理，P2 为随后补齐；它们是体验修复顺序，并非安全漏洞评级。

## P1：优先处理

### 01. 凭据编辑切换分类会丢掉未保存输入

- 触发：展开态在密钥与密码中填写生成/导入/密码表单，切到左侧 SSH 连接，再回来。
- 当前行为：路由替换使 CredentialsPage 卸载，页面和输入状态重置。保存中的 busy 状态也没有传给设置外层，左栏仍可切走。
- 建议：保存所在子页和非敏感草稿；敏感输入离开前用页面内的“继续编辑 / 放弃”保护，不对所有普通切换弹确认框。保存期间统一处理离开操作和完成反馈。
- 验收：无修改直接离开；有修改不会无提示丢失；折起/展开保留页面；保存期间切页结果明确；敏感输入不额外明文落盘。
- 依据：[路由切换](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:315)、[组件分支](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:961)、[内部状态及卸载](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/CredentialsPage.ets:19)。

### 02. 保存项目可能忽略刚填写的目录

- 触发：已有项目中填好另一台机器的目录，直接按“保存项目”。
- 当前行为：只有“添加位置”才把输入转为位置记录；“保存项目”只保存已添加的位置。刚输入的有效目录会被忽略。已有位置点击仅设为默认，没有编辑和移除入口。
- 建议：位置改为明确的列表/编辑子页，每项可编辑、解绑、设为默认；新增编辑只保留一个明确的提交动作。未提交的位置不能在保存项目时被静默丢弃。
- 验收：新增、修改、移除均有闭环；输入未提交时可见提示；变更默认位置不改变旧会话实际运行位置。
- 依据：[位置草稿](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/ProjectEditor.ets:29)、[添加位置](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/ProjectEditor.ets:34)、[保存项目](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/ProjectEditor.ets:109)。

### 03. 删除连接连带清掉本地会话，操作范围过大

- 当前行为：确认区已说明影响，也有取消入口；但确认后会移除项目位置、本地会话记录、终端工作区。
- 影响：用户想整理一条连接配置，却必须同时放弃工作历史。确认文案只能降低误操作概率，不能解决职责混在一起的问题。
- 建议：默认移除连接并保留历史，会话标为“连接已移除”，支持重新绑定；“同时清理历史”成为独立且明确的二级操作。有活跃终端时说明断开范围。
- 实现前提：当前数据模型要求会话引用有效主机，需增加已移除连接的历史状态或连接快照，不能只从 hosts 数组删除，否则持久化校验会失败。
- 依据：[删除转换](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/model/HostRemoval.ets:25)、[确认及关闭终端](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:639)、[数据校验](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/service/WorkbenchStore.ets:90)。

### 04. 切换会话会强制回到终端

- 触发：会话停在 Git 图、文件浏览或已经收起工具，再从左侧点这个会话。
- 当前行为：每次点击会话都调用打开终端，会改变工具选择并展开工具；空闲终端可能自动连接。重复点当前会话也如此。
- 建议：选会话只恢复对应工作区上次的工具、滚动位置和开合状态；新会话第一次进入才默认打开终端。保留同一项目位置共享终端的现有设计，但需要让用户知道共享范围。
- 依据：[会话点击](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:831)、[打开工具](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:537)。

### 05. 顶部隐藏后，全局会话入口也被藏掉

- 触发：窄屏进入工具，隐藏顶部，再想切换项目/会话。
- 当前行为：工具菜单没有直接的项目入口；需要先收起工具，再从任务草稿的更多菜单打开列表，或先恢复顶部。
- 建议：保留一个不随顶部隐藏的全局“项目/会话”入口；与工具区域的开合按钮分工明确。优先复用现有紧凑控制行，避免另加整行导航。
- 验收：顶部和右侧工具栏任意隐藏组合下，一次操作能打开项目列表；系统返回只处理当前最内层页面/编辑，不用于猜测恢复导航入口。
- 依据：[工具菜单](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/ToolWorkspacePane.ets:110)、[隐藏顶部后的控制](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/ToolWorkspacePane.ets:199)、[任务入口](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/ConversationPane.ets:141)。

### 06. 首次连接和凭据管理没有连成完整流程

- 当前行为：首次引导先保存机器，再要求填有效目录并创建项目/会话，随后才发起 SSH；新主机默认私钥认证且没有绑定凭据。认证页只有 host 已绑定 credentialId 时才提供使用保存凭据的入口。
- 影响：即使凭据库已有密钥，也可能必须退到设置绑定；只想先验证能否连接的新用户，还得先理解项目目录。
- 建议：第一条成功路径改为“机器信息 → 选择已有凭据或本次输入 → 指纹确认/认证 → 终端”。起始目录默认 `~/`，项目绑定可稍后完成。从认证页进入凭据管理后应能返回当前连接并选中刚保存的凭据。
- 验收：已有凭据可直接选；无凭据可本次输入；失败重试不重复创建项目；不必预先知道项目目录即可打开终端。
- 依据：[首次引导](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:273)、[目录步骤](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/SetupPane.ets:84)、[认证页凭据分支](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/SshConnectionPane.ets:41)。

### 07. 展开态分屏规则尚未覆盖项目和首用页面

- 当前行为：设置采用左右分栏；项目列表仍是全宽遮罩上的 296vp 抽屉，选择会话立即收起；项目编辑仍在最大 440vp 的居中弹窗；首用页面仍为最大 520vp 的单列。
- 建议：空间足够时，项目导航可以固定在左侧，选择只更新右侧；项目配置进入右侧详情。首次设置左侧放步骤/机器摘要，右侧放配置。窄屏使用逐页导航，暂时性短操作才使用浮层。
- 验收：按可用宽度而非型号或高度判断；窄屏不硬塞多栏；展开、折起、弹出键盘都不重置草稿和页面；用户主动收起左栏后不会被导航强制打开。
- 依据：[抽屉宽度](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:875)、[编辑弹窗](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:1178)、[遮罩](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:1197)、[首用布局](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/SetupPane.ets:133)。

## P2：随后补齐

### 08. 连接列表状态不准确

“未连接”是硬编码，与实际 SSH 会话无关。建议配置列表不显示连接状态，或显示由真实会话汇总的“2 个终端已连接”。不能把已保存、凭据已绑定、网络可达、SSH 已认证混成一个绿色状态。

依据：[连接行](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:938)。这是代码明确错误，可与 P1 小修一起处理。

### 09. 项目/会话只能增长，缺少整理入口

会话默认名常为“SSH 终端”，没有重命名、归档和删除入口；项目也缺少移除入口。建议先补会话重命名与归档，项目的空状态提供添加运行位置。归档不自动关闭仍运行的终端；不可恢复删除单独确认。统一使用“项目、会话、终端”三个层级，减少 Project、任务、会话交替命名。

依据：[新会话](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:685)、[会话行](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:819)。

### 10. 终端阅读位置和链接体验不完整

- 切换终端会卸载原终端视图，再次打开创建 WebView/xterm 并回放输出，没有保存滚动位置或选择。SSH 本身不会因此断开；具体跳动程度仍待真机复现。建议缓存有限数量的终端视图，至少按 ID 恢复滚动位置。
- URL 点击先 preventDefault，再调用未注册的 openLink，因此当前没有打开动作。建议提供“浏览器打开 / 复制链接”；只允许明确的 HTTP(S) 跳转，不把任意协议交给系统。
- 当前标签 × 立即关闭 SSH，建议在有连接时把动作明确为“断开并关闭”，增加适当的误触保护；未连接标签直接关闭即可。远程进程是否结束取决于 shell 和程序，不能承诺关闭后可无损恢复。

依据：[终端重建](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/ToolWorkspacePane.ets:245)、[输出回放](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/TerminalPane.ets:35)、[链接处理](/Users/hanbing/gitrepo/Nervlet/NervletSSH/web-terminal/src/main.js:88)、[桥接注册](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/TerminalPane.ets:87)、[关闭 SSH](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/service/ssh/SshSessionManager.ets:151)。

### 11. 重复状态行仍占空间

顶部显示任务/主机，终端有 44vp 标签行，连接成功后又有 44vp 的连接状态行。建议把连接状态做成标签附近的小状态点和详情菜单，合并重复的主机文字，优先省掉整行。保留按钮触控尺寸，别通过继续缩小文字和触控区节省空间。

依据：[全局顶部](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:713)、[终端标签](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/ToolWorkspacePane.ets:176)、[额外状态行](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/TerminalPane.ets:72)。

### 12. 当前可用能力和视觉重点不一致

Agent 尚未接入是已确定的阶段安排，不作为缺陷；但当前任务草稿仍保留类似聊天的输入框和永久禁用的发送按钮，展开时还会占主内容的一部分。建议当前阶段默认以 SSH 工作区为主，草稿可按需打开；语音说明改成“转成文字并保存草稿”。四个工具常驻入口继续保留，Git/Diff/文件浏览未接入时在入口或紧邻说明中明确状态，避免用户点进去才发现不能使用。

依据：[发送禁用](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/ConversationPane.ets:199)、[当前能力说明](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/components/ConversationPane.ets:229)、[语音文案](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/pages/Index.ets:1159)、[展开布局](/Users/hanbing/gitrepo/Nervlet/NervletSSH/entry/src/main/ets/model/WorkbenchLayout.ets:9)。

## 推荐的下一版结构

- 展开且空间足够：左侧窄项目/会话导航，右侧主工作区，最右保留现有四项工具条。项目/设置详情替换右侧内容；用户可以主动收起左栏。Agent 尚未接入时，草稿不默认分走半个终端。
- 折起：主工作区单页显示，一个始终可达的项目入口打开列表，选中返回内容。设置和表单逐级进入。
- 全局项目入口、当前工具切换、面板收起是三种不同职责，图标、位置和返回行为始终一致。
- 任何尺寸变化只改变布局；任何普通导航都应尊重用户的编辑进度和上次工作位置。

## 建议实施顺序与后续真机验收

1. 先修保存/删除范围和状态正确性：01、02、03、04、08；同时修复无动作的 URL。
2. 再打通连接与导航：05、06、07，并补会话改名/归档。
3. 最后优化终端阅读现场、重复状态行和阶段能力表达：10、11、12。

下一次真机应重点覆盖：空数据首用且不知道目录；已有密钥但主机未绑定；认证失败再试；编辑中切分类和折起/展开；两个终端间切换并保留上滚位置；顶部/侧栏所有隐藏组合；系统返回和软键盘返回；删除连接但保留历史；系统深浅主题切换。不得用真实连接或凭据的不可恢复删除来替代测试数据验证。
