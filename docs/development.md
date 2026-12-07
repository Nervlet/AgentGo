# 开发与发布

[返回项目首页](../README.md) · [开发约定](../AGENTS.md) · [Runtime 与浏览器方案](runtime-browser-matrix.md)

## 从源码构建

构建环境：macOS、DevEco Studio 或 Command Line Tools（API 26.0.1 或更高）、Node.js 22.21+、npm 11+、JDK 21、Go 1.26+，以及 `make`、`perl`、`clang`、`cmake`、`ninja`、Python 3。

```sh
git clone git@github.com:Nervlet/AgentGo.git
cd AgentGo
cp build-profile.example.json5 build-profile.json5
ohpm install --all
npm ci --prefix packages/mobile-agent
node scripts/prepare-agent-runtime.mjs
node scripts/build-hap.mjs
```

默认构建 `default` 产品的 debug HAP；没有签名配置时产物为 unsigned HAP。侧载前配置设备授权和签名，Dev 构建用 `node scripts/build-hap.mjs --product dev`。`prepare-agent-runtime.mjs` 生成随 HAP 打包的远端 Runtime；首次连接按需上传，更新时等待任务空闲再切换，不降级、不重放任务。同一 SSH 用户和同一环境的设备共享远端服务；纯界面改动复用现有运行包。详见[安装与更新机制](../packages/remote/README.md#runtime-and-installation)。

## 真机部署与检查

```sh
# 首次准备官方 DevEco CLI（也可通过 DEVECO_CLI 指定已有入口）
npm install --prefix ~/Library/Caches/AgentGo/tools/deveco-cli/1.3.0-stable \
  --ignore-scripts --no-audit --no-fund @deveco/deveco-cli@1.3.0-stable

# 将示例地址换成 hdc list targets 中的设备地址或序列号
HDC_TARGET=127.0.0.1:13379
node scripts/deploy-dev.mjs --target "$HDC_TARGET"
node scripts/deploy-dev.mjs --target "$HDC_TARGET" --full
node scripts/deploy-dev.mjs --target "$HDC_TARGET" --stop
```

首次部署建立完整基线；兼容的 UI 改动使用签名 HQF 热重载，资源、原生库或 Runtime 变更走完整构建。`--full` 用于冷启动和覆盖安装检查，`--stop` 结束监听。脚本读取 `build-profile.json5` 或 `.signing/build-profile.json5` 中的 Dev 签名，不改正式产品配置。CI 和正式版使用完整构建流程。参见华为[热重载](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-hot-reload/)及 [CLI 命令](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-deveco-cli-options/)。

```sh
# 首次测试依赖见 tests/README.md
node scripts/test.mjs
node scripts/check-localization.mjs
node scripts/check-design-tokens.mjs
node scripts/check-line-length.mjs
```

不同测试入口及依赖见[测试说明](../tests/README.md)和 [SSH 集成测试](../tests/ssh/README.md)。开发前阅读 [AGENTS.md](../AGENTS.md)。模型提示词和工具说明使用英文，界面文案写入 `entry/src/main/resources/{base,en_US,zh_CN}`。逻辑测试不能替代真机上的宽窄窗口、折叠、主题、键盘和草稿验证。

## 华为账号与云空间接入

**账号授权**：Account Kit 只获取 `openid` / `idtoken`，不获取完整账号资料，不使用 Client Secret，也不需要自建账号服务器。ID Token 仅在本机内存中验签和校验应用 Client ID、有效期及 nonce，不进入 SSH、模型请求或诊断日志。稳定版与 Dev 分别核对 AGC 账号服务、签名指纹和 Client ID。非默认 Client ID 配置在 entry 模块的 `metadata.client_id`，不能填项目 Client ID 或 Client Secret。参见[接入指导](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/account-client-id)和 [ID Token 验证](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/account-faq-12)。

**云空间**：按[华为接入指导](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/data-sync-with-cloud/)启用 ArkData 端云结构化数据同步。创建容器 `agentgo_sync`（`agentgo_sync.db`），创建数据类型 `SyncRevision` 和 `SyncSecretRevision`，各含 `id`（String）及 `envelope`（**Encrypted String**）。凭据与网络订阅只进入后者；本机数据库加密，收到的凭据重新存入 HUKS。debug 接开发环境，release 接生产环境，正式版与 Dev 各自隔离。生产环境字段只能增加，发布前请核对配置。编译或本地模拟通过不代表云侧已开通。

## 发布

Dev 和正式版共用 `main` 的源码，应用市场限制只在正式构建生效。不为每个版本长期留分支。审核期间需要冻结候选或独立修复时，才从选定的提交开短期分支，例如 `release/1.2.5`；审核修复同步回 `main`，发布后可删除临时分支。

1. 选定候选提交，在其上更新 [AppScope/app.json5](../AppScope/app.json5) 的 `versionName`、`versionCode` 和 [CHANGELOG.md](../CHANGELOG.md) 的版本段落。
2. 从候选提交构建并验证正式包。应用市场送审时记录源码提交号、提交的 `versionName` / `versionCode` 和签名 `.app` 的 SHA-256；Dev HAP 和审核预览不能作为正式提交包。
3. 用不可移动的 `vX.Y.Z` 标签标记实际发布的源码。如果审核需要改代码，用修正后的新候选重新构建和记录；线上紧急修复从正式标签切出，修完同步回 `main`。

[HarmonyOS release](../.github/workflows/harmony-release.yml) 启用时，`main` 只更新 GitHub Dev 预发布，`vX.Y.Z` 标签构建 GitHub 正式发布包。应用市场送审和上架仍单独操作；付费下载、购买权益和加密分发以应用市场分发流程验证，不用侧载或 IAP 沙箱替代。Runtime 独立编号，同一版本及平台的归档不可变。

## 仓库地图

| 目录 | 职责 |
| --- | --- |
| [`entry/`](../entry/) | HarmonyOS 原生 App（ArkTS / ArkUI），使用 SSH / SFTP / PTY 连接项目主机 |
| [`packages/mobile-agent/`](../packages/mobile-agent/) | 本机 Pi、Codemode 与原生工具桥接 |
| [`packages/remote/`](../packages/remote/) | 远端 Pi Runtime、Skills 与 [JSONL 协议](../packages/remote/protocol.md) |
| [`packages/application/`](../packages/application/) | App 和 Pi 共用的能力契约 |
| [`plugins/`](../plugins/) | 随 Runtime 打包的网络加速、网页访问、浏览器操作等集成 |
| [`scripts/`](../scripts/) · [`tests/`](../tests/) | 构建、发布、校验及回归测试 |
