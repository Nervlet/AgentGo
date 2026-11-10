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
| `node scripts/test.mjs client` | `tests/` 客户端逻辑与 `packages/mobile-agent/test/`，不含原生探针 |
| `node scripts/test.mjs native` | `tests/**/*-native.test.mjs`：编译 C++ 探针并启动本地 SSH 服务，需 macOS clang 与 OpenSSL（`NERVLET_TEST_OPENSSL`），缺少依赖时跳过 |
| `node scripts/test.mjs remote` | `packages/remote/tests/` |
| `node scripts/test.mjs markdown` | `packages/chat-markdown/test/` |
| `node scripts/test.mjs plugins` | `plugins/packages/*/test/` |
| `node scripts/test.mjs e2e` | 本地模型服务 + 真实 Pi 进程的端到端链路，不使用真实模型账号 |

## 约定

- ArkTS 由 `helpers/ets-loader.mjs` 编译执行（编译器优先 `NERVLET_TYPESCRIPT`）；页面控制器经 `helpers/arkui-controller.mjs` 去掉视图后执行真实方法。替身放在 `helpers/`，数据样本放在 `fixtures/`。
- 断言界面文案时用 `helpers/localization.mjs` 的 `zh('资源名')`，不要写死中文，改文案时测试不用跟着改；远端协议原文等输入数据除外。
- 测行为，不测源码文本。只有 Node 无法执行、又容易被改坏的 ArkUI 接线（如列表容器、回调 receiver）才允许断言源码。
- 新规则优先直接测模型或服务；组件测试只补充需要页面状态的交互。
- 测试按职责命名，不以某次改版命名；日志放临时目录。

真机冒烟检查：`node scripts/device-check.mjs --target IP:端口 [--install HAP]`。它按控件 id 打开各设置页、测试一个已保存的 SSH 连接、打开会话管理，并截图和检查应用日志，结果放在临时目录；不输入文字也不发消息，App 不在前台（如锁屏）时直接停止。

真实 SSH 探针见 [ssh/README.md](ssh/README.md)。逻辑测试不替代 ArkTS 编译和真机检查（深浅色、键盘、后台恢复、折叠）。
