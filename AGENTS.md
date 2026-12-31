# 给后续开发兔子遮罩的 AI

这个项目已经配置了固定签名和自动更新。除非用户明确要求改动升级架构，否则遵循下面的规则；不要把每次迭代重新变成手工重装和重新授权。

## 每次改完功能的步骤

1. 修改源码和测试，不要把版本号当成功能代码顺手乱改。
2. 在 `rabbit-mask` 下运行 `./build.sh` 和 `./test.sh`。`test.sh --cover` 会短暂全屏遮挡；只有用户允许或确认当前不打扰时再运行。
3. 提交功能改动到 `main`。**提交前**确认 `git status` 中没有 `.build/`、`dist/`、日志、密钥、`.p12`、PIN 配置或本地更新文件。
4. 在工作区干净且 `main` 没有落后远端时运行：

   ```bash
   ./scripts/release.sh <更高的三段版本号> "<给人看的更新说明>"
   ```

   脚本会运行测试、固定签名构建、更新版本和 build、提交发布版本、打标签、推送到 GitHub，并把已签名更新发布到本机。它允许把尚未推送的功能提交随发布一起推送；不要绕过它手工发布。
5. 应用正在运行或正在遮挡时，由应用在未遮挡时自动切换。不要强制结束它，不要直接覆盖正在运行的应用，不要要求用户重新授权。

## 不要做的事

- 不要删除、重建或用 `--force` 之类方式轮换 `RabbitMask Local Signing` 身份。已有身份永久保留；换证书会让所有 TCC 权限重新变成“新应用”。
- 不要运行 `tccutil reset`、清理“辅助功能/输入监控”授权，除非用户明确要求执行从 ad-hoc 到固定签名的**第一次迁移**。发布和普通升级绝不能清权限。
- 不要把私钥、PKCS#12、私钥备份、个人配置、日志或生成的 `.app`/zip 提交进 Git。仓库只跟踪公开证书和预期 requirement。
- 不要在清单里伪造另一个签名者或用 ad-hoc 构建做正式发布。应用只信任当前运行应用自己 requirement 验证通过的包。
- 不要绕过更新安全闸门：遮挡、指纹验证、设置窗口中不能切换；遮挡请求优先。不要用进程内 `dlopen`/任意代码替换冒充原生更新的免重启。
- 不要靠强制退出、`killall` 或重启整台 Mac 让更新生效。

## 关键位置

- 方案说明：`04-热更新与固定签名方案.md`。
- 签名和构建：`rabbit-mask/scripts/setup_signing.sh`、`rabbit-mask/build.sh`。
- 更新实现：`rabbit-mask/Sources/RMUpdateController.*`、`RMUpdateVerifier.*`、`RMUpdateInstaller.*`、`RMUpdateManifest.*`。
- 更新接入：`rabbit-mask/Sources/RMAppDelegate.m`。
- 发布和恢复：`rabbit-mask/scripts/release.sh`、`install_release.sh`、`restore_previous.sh`、`swap_apps.py`。
- 自动测试：`rabbit-mask/Tests/UpdateTest.m`，以及原有 PIN、指纹、遮罩测试。
- 更新目录：`~/Library/Application Support/RabbitMask/Updates`，正式安装路径固定为 `/Applications/兔子遮罩.app`。

## 签名身份安全

固定身份的名称是 `RabbitMask Local Signing`，私钥在本机登录钥匙串，公开证书在 `rabbit-mask/signing/`。如果 `setup_signing.sh --check` 说身份或证书不匹配，不要新建证书来“修好”它；先请用户恢复原登录钥匙串。只有换机器或恢复原私钥后仍确实没有身份时，才需要用户重新做一次授权迁移。

Git 提交作者已配置为 `xfLhm <59000760+xfLhm@users.noreply.github.com>`，避免公开泄露个人邮箱。GitHub 远端使用已验证的 SSH 密钥；不要把访问令牌写进仓库或应用。
