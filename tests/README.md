# 测试

在项目根目录使用 Node 22.12+：

```sh
node scripts/test.mjs
node scripts/test.mjs client
node scripts/test.mjs remote
node scripts/test.mjs markdown
node scripts/test.mjs e2e
```

客户端测试按 agent、chat、credentials、projects、settings、ssh、storage、terminal、workbench、shared、tooling 分组。helpers 提供 ArkTS 转译与平台替身，fixtures 只描述当前 v4 的真实数据结构。

客户端逻辑默认使用 DevEco Studio 内置 TypeScript，也可设置 `NERVLET_TYPESCRIPT=/path/to/typescript/lib/typescript.js`。密钥测试需要 macOS clang 与 OpenSSL，默认使用 Homebrew 的 openssl@3，可通过 `NERVLET_TEST_OPENSSL` 指定目录。

remote 和 e2e 需要先安装 `remote/` 锁定的 npm 依赖，markdown 需要 `chat-markdown/` 的依赖。E2E 启动临时本地模型服务和 Pi 进程，不使用真实模型账号；设置 `NERVLET_E2E_CLI` 可对打包后的远端 CLI 运行同一套用例。

单元测试覆盖当前数据读写、坏数据防覆盖、会话生命周期、认证、自动恢复、长会话定位和导航状态；不再验证旧版自动迁移。真实 SSH 集成探针见 [ssh/README.md](ssh/README.md)。这些检查不替代 ArkTS 编译或折叠屏真机交互验证。
