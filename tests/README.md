# 工作台数据回归测试

在项目根目录运行：

```sh
node --test tests/workbench-state.test.mjs tests/voice-input.test.cjs
```

脚本直接加载并转译项目中的 `WorkbenchModels.ets` 和 `WorkbenchStore.ets`，以本机 mock 替代 HarmonyOS Preferences。无需安装 npm 包：默认使用已安装 DevEco Studio 自带的 TypeScript。其他安装位置可以指定已有编译器：

```sh
NERVLET_TYPESCRIPT=/path/to/typescript/lib/typescript.js node --test tests/workbench-state.test.mjs
```

覆盖首次空态、任务草稿隔离与共享工作区、工具标签行为、长 Unicode 会话、未知凭据字段排除、保存顺序、坏数据、旧格式兼容和磁盘写入中断恢复。

语音测试额外覆盖不支持设备、拒绝权限、取消和迟到回调、引擎创建竞争、最终结果只回填一次、超时释放与错误清理；不会实际申请麦克风。

这些测试验证数据层行为，不能替代 ArkTS 编译、设备 Preferences 实测或原生交互验收，也不会建立 SSH 连接或执行用户命令。
