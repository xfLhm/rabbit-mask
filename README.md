# 兔子遮罩 · AI 安装分支

这是给 AI 助手和愿意手动执行命令的人使用的安装入口。它不存放应用二进制，源码来自公开仓库的固定发布标签。

官网：[xfLhm.github.io/rabbit-mask](https://xfLhm.github.io/rabbit-mask/)  
源码：[xfLhm/rabbit-mask](https://github.com/xfLhm/rabbit-mask)

## 安装

给能执行终端命令的 AI 助手：

> 在一个新建的文件夹里克隆 `ai-install` 分支，阅读 README 和安装脚本，确认理解后运行脚本。

手动执行：

```bash
git clone --depth 1 --branch ai-install https://github.com/xfLhm/rabbit-mask.git rabbit-mask-install
cd rabbit-mask-install
./install.sh
```

官网上有可直接复制的完整提示词。脚本只支持 **Apple 芯片、macOS 14 或更新版本、Command Line Tools 可用** 的 Mac。

## 脚本会做什么

1. 检查 macOS 版本、`arm64`、Git 和 Command Line Tools。
2. 从官方仓库克隆当前固定的发布标签，并核对提交号。
3. 在临时目录中执行 `build.sh --adhoc`，仅在本机构建。
4. 核对应用包、Bundle ID 和本机签名完整性。
5. 通过同目录暂存，把应用移动到 `/Applications/兔子遮罩.app`。
6. 删除临时源码和暂存目录，并列出接下来需要手动完成的系统授权和 PIN 设置。

当前分支固定的源码版本是 `v0.3.3`，提交为 `591f77679f5568a39c755ef3c62b41be212ac545`。这个分支只包含发行入口；应用源码始终来自公开仓库。

## 脚本不会做什么

- 不下载第三方安装包，也不在这个分支里分发 `.app` 或 zip。
- 不复用作者的 `RabbitMask Local Signing` 证书，不读取或写入你的私钥。
- 不安装证书、信任根或描述文件，不修改系统安全设置。
- 不关闭 SIP 或 Gatekeeper，不运行 `sudo`，不索取密码、GitHub 令牌或 PIN。
- 不覆盖、删除或升级已有应用；检测到 `/Applications/兔子遮罩.app` 或正在运行的兔子遮罩时会停止。
- 不调用 `tccutil`，不清空辅助功能或输入监控授权，不自动打开应用。

这里的应用是在你的 Mac 上从源码构建，并使用本机 ad-hoc 签名，不是经 Apple 公证的现成发行包。它不接入你本机的自动更新；重新构建后，macOS 可能再次要求辅助功能授权。

## 安装后需要手动完成

1. 打开“应用程序”里的“兔子遮罩”。
2. 在设置窗口请求辅助功能权限；到“系统设置 → 隐私与安全性 → 辅助功能”中打开“兔子遮罩”。如果系统列出了“输入监控”，也请打开它。授权后退出并重新打开应用。
3. 在设置窗口设置 4 位数字 PIN 并保存。
4. 关闭设置窗口，重新打开应用，或从菜单栏兔子图标选择“立即遮挡”。
5. 遮挡后如果 Touch ID 可用：按空格，再轻触 Touch ID；也可以直接输入 4 位 PIN。

这些步骤必须由你本人操作。AI 可以执行安装命令，但不能替你点击 macOS 的系统授权，也不应该代你设置或索要 PIN。

## 使用边界

兔子遮罩用于短暂离座时挡住屏幕和键鼠输入，并让后台任务继续运行。它不是 macOS 原生锁屏，不能阻止有意攻击、强制退出、重启、SSH 控制，也不能替代 FileVault 或系统账户安全。真正敏感的数据或长时间离座，请使用 macOS 原生锁屏。

兔子遮罩本身不注册账号、运行时不发起网络请求；安装过程会访问 GitHub。你和 AI 助手的交互受该 AI 服务自身的规则约束。

## 更新和卸载

当前安装通道不自动更新，也不会覆盖已有应用。要安装新版本，请先退出应用并自行移走旧版，再用新的安装分支重新运行脚本；系统可能要求重新授权。

卸载时可以退出应用，再把 `/Applications/兔子遮罩.app` 移到废纸篓。应用配置留在 `~/Library/Application Support/RabbitMask/`，需要时由你自行处理。不要为了安装或升级运行 `tccutil reset`。

## 维护

每次发布新版本并打标签后，需要把 `install.sh` 顶部的 `SOURCE_TAG` 与 `SOURCE_COMMIT` 一起更新到这个标签对应的提交，运行分支测试，再更新 `ai-install` 分支。不要让它自动跟随 `main`；安装入口应始终对应明确、可复现的发布版本。

分支内测试不会写入真实的 `/Applications`：

```bash
RABBITMASK_TEST_SOURCE_REPO="/path/to/rabbit-mask" ./tests/install_test.sh
```

不依赖本地仓库时，可以省略 `RABBITMASK_TEST_SOURCE_REPO`，测试会使用公开 GitHub 仓库。
