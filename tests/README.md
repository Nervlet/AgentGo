# 测试

在仓库根目录使用 Node 22.21+。首次运行先准备各子包依赖：

```sh
npm ci --prefix scripts/ci --ignore-scripts
npm ci --prefix packages/mobile-agent
npm ci --prefix packages/remote --ignore-scripts
npm ci --prefix packages/chat-markdown
npm ci --prefix plugins/packages/network-proxy --ignore-scripts --legacy-peer-deps
```

| 命令 | 范围 |
| --- | --- |
| `node scripts/test.mjs` | 以下全部测试 |
| `node scripts/test.mjs client` | `tests/` 客户端逻辑与 `packages/mobile-agent/test/` |
| `node scripts/test.mjs remote` | `packages/remote/tests/`，含 SDK 与 Unix socket 集成 |
| `node scripts/test.mjs markdown` | `packages/chat-markdown/test/`，纯解析器与打包产物；ArkTS 展示状态归 `client` |
| `node scripts/test.mjs plugins` | `plugins/packages/*/test/` |
| `node scripts/test.mjs membership` | 无自建服务的会员状态机、本机试用、账号与环境隔离、分页恢复、发货顺序、真实 ES256 / 证书链校验；华为原生 API 替身仅在测试注入，真机支付另行验收 |
| `node scripts/test.mjs e2e` | `tests/agent/remote-e2e.test.mjs`，本地进程端到端验证 |

客户端测试按功能分组。所有 ArkTS 测试通过 `helpers/ets-loader.mjs` 选择编译器：优先 `NERVLET_TYPESCRIPT`，其次项目 TypeScript，最后 DevEco Studio。非默认位置可设置 `NERVLET_TYPESCRIPT=/path/to/typescript/lib/typescript.js`。加载器按文件名和源码复用编译结果，每次加载仍创建独立的 VM、导出对象和注入环境；源码改变时重新编译。组件控制器共用 `helpers/arkui-controller.mjs`，只移除原生视图和已知装饰器，执行生产代码中的真实方法。聊天展示与列表模型共用 `helpers/conversation-list-model.mjs` 的依赖装配，Markdown 流式展示测试位于 `tests/chat/conversation-presentation.test.mjs`。终端字体和交互测试共用 `helpers/web-terminal-harness.mjs`，分别控制字体加载、输出解析和动画帧。

`tests/tooling/harmony-release.test.mjs` 使用 `scripts/ci` 锁定的 JSON5/YAML 依赖，覆盖触发策略、签名 bundle、包身份和摘要、滚动发布失败保护及版本 tag 防覆盖；GitHub API 使用本地替身，不上传真实签名、不创建 Release。`tests/tooling/runtime-distribution.test.mjs` 覆盖 Dev/正式版 CNB 优先及 GitHub 回退、两渠道运行包滚动覆盖、上传失败保留旧附件、HAP 发布后清理及正式版本防覆盖；`tests/agent/remote-runtime-cache.test.mjs` 覆盖手机磁盘缓存、摘要、跳转、续传和取消。发布测试使用隔离的非运行包样本与 API 替身，不上传真实附件。这些测试不能代替 GitHub runner 发布、CNB 匿名下载和手机网络真机验证。

测试替身集中在 `helpers/`，数据样本放在 `fixtures/`。保留行为断言：保存失败不丢草稿、并发合并、协议恢复、凭据隔离、导航与折叠状态等；不以删除用例数量作为整理目标。新增业务规则优先直接测试模型或服务，组件测试只补充需要页面状态参与的交互。源码检查仅保留 Node 无法执行的关键 ArkUI 接线（如 live builder 引用、回调 receiver），不重复检查字号、间距或方法存在性；视觉验收仍需真机。测试按当前职责命名，不以一次改版的名称命名。模块边界检查禁止 `core` 反向引用 `features`、`pages` 或 `app`。

密钥测试需要 macOS clang 与 OpenSSL，默认使用 Homebrew 的 openssl@3，可通过 `NERVLET_TEST_OPENSSL` 指定目录。E2E 启动临时本地模型服务和真实 Pi 进程，不使用真实模型账号；`NERVLET_E2E_CLI` 可指定打包后的 CLI。它验证进程与协议链路，不代表真实 provider 或手机网络已通过。

真实 SSH 集成探针需要额外准备，见 [ssh/README.md](ssh/README.md)。逻辑测试不替代 ArkTS / Native 编译，也不替代真机深浅色、键盘、后台恢复及展开 / 折起检查。构建与测试日志放在临时目录或已忽略的产物目录，不提交逐轮验收记录。
