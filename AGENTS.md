# 给后续开发兔子遮罩的 AI

这个项目已经配置了固定签名和自动更新。除非用户明确要求改动升级架构，否则遵循下面的规则；不要把每次迭代重新变成手工重装和重新授权。

## Git 分支与合并

- 功能、缺陷、重构、文档和网站改动都先从最新、干净的 `main` 新建独立分支，分支名使用 `feat/`、`fix/`、`docs/` 或 `chore/` 前缀加小写英文短名。不要直接在 `main` 上开发；只有发布脚本生成版本提交和标签是例外。
- 在分支上按完整改动拆分提交。合并前解决与最新 `main` 的冲突，并在最终合并结果上重新运行验证。测试未通过、工作区含生成物或秘密文件时不合并。
- 验证通过后再合并回 `main`，不要用强推或重写共享历史来绕过主线更新。合并后留在 `main` 再验证一次，然后才能发布。
- `ai-install` 是独立的长期分支，不合并进 `main`，也不从 `main` 自动跟随；它仍按“官网与 AI 安装分支”的规则在发布后直接更新和测试。

## 每次改完功能的步骤

1. 按 Git 规则从最新 `main` 新建分支，再修改源码和测试。不要把版本号当成功能代码顺手乱改。
2. 在 `rabbit-mask` 下运行 `./build.sh` 和 `./test.sh`。`test.sh --cover` 会短暂全屏遮挡；只有用户允许或确认当前不打扰时再运行。
3. 在功能分支上提交改动。**提交前**确认 `git status` 中没有 `.build/`、`dist/`、日志、密钥、`.p12`、PIN 配置或本地更新文件。
4. 分支验证通过后合回 `main`，在合并后的 `main` 再运行验证。工作区干净且 `main` 没有落后远端时再运行：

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
- 不要直接提交到 `main`、强推或重写已共享的主线历史，也不要把未验证的分支合进去。发布脚本自动创建的版本提交和标签除外。

## 关键位置

- 方案说明：`04-热更新与固定签名方案.md`。
- 签名和构建：`rabbit-mask/scripts/setup_signing.sh`、`rabbit-mask/build.sh`。
- 更新实现：`rabbit-mask/Sources/RMUpdateController.*`、`RMUpdateVerifier.*`、`RMUpdateInstaller.*`、`RMUpdateManifest.*`。
- 更新接入：`rabbit-mask/Sources/RMAppDelegate.m`。
- 发布和恢复：`rabbit-mask/scripts/release.sh`、`install_release.sh`、`restore_previous.sh`、`swap_apps.py`。
- 自动测试：`rabbit-mask/Tests/UpdateTest.m`，以及原有 PIN、指纹、遮罩测试。
- 更新目录：`~/Library/Application Support/RabbitMask/Updates`，正式安装路径固定为 `/Applications/兔子遮罩.app`。
- 官网：`docs/`，静态单页，GitHub Pages 从 `main` 的 `/docs` 发布。
- AI 安装入口：GitHub 的 `ai-install` 分支（不在 `main` 中）。它只包含说明、安装脚本和隔离测试；应用源码从明确的发布标签获取。

## 官网与 AI 安装分支

- 官网的安装主路径仍是让用户在自己的 Mac 上从源码构建；页面分首屏、功能、AI 安装、使用边界四段。文案必须继续区分“源码本机安装”和 macOS 原生锁屏，不要承诺系统级安全。保持静态，不引入外部字体、统计、Cookie 或第三方脚本。
- 外部用户没有本机 `RabbitMask Local Signing` 私钥，不能复用固定签名更新链。`ai-install` 是独立的源码安装通道：每台 Mac 使用 `build.sh --adhoc` 在自己的临时目录构建，只安装到本机 `/Applications`；不上传它的构建产物，不写更新清单，不把它冒充正式签名发行包，也不修改正式更新流程。
- `ai-install/install.sh` 固定 `SOURCE_TAG` 与 `SOURCE_COMMIT`，已存在或正在运行的应用绝不覆盖，不运行 `sudo`、`tccutil reset`，不安装证书，不自动打开应用。绝不向该分支提交 `.app`、zip、私钥、证书或日志。
- 每次 `release.sh` 发布新版本后，再更新 `ai-install` 分支：把 `SOURCE_TAG` 和 `SOURCE_COMMIT` 改为新标签及其提交，运行该分支的 `tests/install_test.sh`，推送分支。官网提示词只指向分支，不需要随版本改动。不要自动跟随 `main`。

## 签名身份安全

固定身份的名称是 `RabbitMask Local Signing`，私钥在本机登录钥匙串，公开证书在 `rabbit-mask/signing/`。如果 `setup_signing.sh --check` 说身份或证书不匹配，不要新建证书来“修好”它；先请用户恢复原登录钥匙串。只有换机器或恢复原私钥后仍确实没有身份时，才需要用户重新做一次授权迁移。

Git 提交作者已配置为 `xfLhm <59000760+xfLhm@users.noreply.github.com>`，避免公开泄露个人邮箱。GitHub 远端使用已验证的 SSH 密钥；不要把访问令牌写进仓库或应用。
