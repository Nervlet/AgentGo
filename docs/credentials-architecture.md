# 凭据管理第一版

## 页面和数据关系

设置分别提供 SSH 连接、密钥与密码两个完整页面。连接编辑页通过凭据选择菜单绑定一个 `credentialId`，也可选择每次输入。多台机器可以绑定同一把密钥。项目、任务、终端仍通过主机配置使用凭据。

凭据详情展示名称、公钥、指纹、类型、关联连接；私钥和密码不在详情反显。密码和加密私钥口令可以更新。删除采用详情页内确认，删除成功后解除本机连接绑定，不操作远程 authorized_keys，不断开既有会话。

生成 Ed25519 的原生工作使用 OpenSSL 随机源和密钥生成 API，输出 OpenSSH 私钥。界面只在保存到加密存储的过程中短暂持有私钥，之后只展示公钥。公钥安装提供复制和操作说明；自动远程安装不在本版内。

## 存储和访问控制

- `CredentialVault` 注入 storage、cipher、access，处理凭据操作、串行写入、身份验证复用与过期结果丢弃。
- `DeviceCredentialStorage` 仅写公开元数据、nonce 和密文到应用沙箱 `credentials-v1.json`，使用临时文件、fsync、rename 替换；临时文件同样只含密文。不会把密码或私钥放进工作台 Preferences。
- `HuksCredentialCipher` 使用 HUKS 持有的 AES-256 密钥，随机 12-byte nonce、GCM 16-byte tag；AAD 绑定凭据 ID 和版本，调换记录或篡改密文解密失败。已有密文但设备密钥丢失时不自动生成替代密钥。
- `DeviceVaultAccess` 使用系统身份验证控件，选择当前可用的指纹、面容或锁屏密码方式；取消、超时和没有已配置认证方式都保持锁定。
- 身份验证成功授予**应用层** 5 分钟访问租期；离开 App 30 秒失效。HUKS 管理的加密密钥不可导出，但本版没有声称 SSH 签名或生物识别租期由硬件执行。SSH 私钥在认证时会短暂进入 ArkTS / Native 内存；ArkTS 字符串不能保证立即清零，原生可控缓冲区执行清理。
- 不保存解密后的凭据缓存，不向 ArkWeb 传递凭据，不提供调试解锁后门。解锁中的多个终端共享一次系统认证请求。
- 本版仅本机使用，无同步 / 私钥导出。卸载、清除数据或丢失设备密钥会影响凭据可恢复性。

## SSH 自动取用

连接握手仍先验证远程主机指纹。进入 auth 阶段后，仅尝试自动读取一次绑定凭据：解锁期间自动认证；已锁定则展示显式“解锁并使用已保存凭据”入口。认证失败不循环重试，保留本次手动输入。

异步读取记录连接 epoch、native handle 和认证请求序号。断开、重新连接、手动认证后，迟到结果丢弃并释放。锁定凭据库不主动断开已经建立的 SSH 通道。

## 密钥格式

- 新生成：Ed25519，OpenSSH 容器，可被 OpenSSH 和当前 libssh2 使用。
- 导入：Ed25519 / RSA 的 OpenSSH / PEM 格式，最大 64 KB。
- 明文 OpenSSH：检查容器、checkints、公开 / 私有部分对应关系和 padding；RSA 通过 OpenSSL pairwise check。
- 加密 OpenSSH：检查容器与公钥，保留原始加密内容；bcrypt 口令在真实 SSH 认证时验证，界面明确提示。
- 加密 PEM：使用提供的口令解码后提取公钥；错误口令导入失败。

## 验证

- 90 项自动化测试通过，见 `verification/credentials-tests.txt`。
- 新生成的密钥、公钥和指纹与系统 OpenSSH 一致；RSA / Ed25519、加密 / 明文、PEM 和错误格式测试通过，原生测试启用 ASan / UBSan。
- HUKS 适配器通过独立 Node AES-GCM 实现验证 nonce、AAD、tag、Unicode、损坏密文及丢失加密密钥行为；这不替代手机 HUKS 实测。
- 实际 native Session 对临时 AsyncSSH 服务完成密码、普通私钥、加密私钥和本模块新生成密钥四组握手 / 认证 / PTY / UTF-8 / resize / Ctrl+C / 多会话 / 断开测试，见 `verification/credentials-native-tests.txt`。
- 签名 HAP 构建通过。手机系统身份验证、HUKS 持久化和界面操作实测仍需在设备解锁后完成；不会绕过系统认证。

参考：[HUKS 加解密](https://github.com/openharmony/docs/blob/master/en/application-dev/security/UniversalKeystoreKit/huks-encryption-decryption-arkts.md)、[鸿蒙用户认证](https://developer.huawei.com/consumer/en/doc/harmonyos-references-V14/js-apis-useriam-userauth-V14)。
