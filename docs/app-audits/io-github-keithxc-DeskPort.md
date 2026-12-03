# DeskPort

DeskPort 在 [GitHub Releases](https://github.com/keithxc/deskport/releases) 发布 macOS arm64 DMG 和 ZIP，并通过 [`keithxc/tap/deskport`](https://github.com/keithxc/homebrew-tap/blob/main/Casks/deskport.rb) 提供同一个 ZIP。已检查的 macOS 包使用 `io.github.keithxc.DeskPort`，要求 macOS 26.0 或更高版本。新版和旧版均无 Sparkle feed 或 Electron 更新配置。

| 安装来源 | 更新检测 | 一键更新 | 更新日志 |
|---|---|---|---|
| GitHub 直装 | GitHub 最新正式版，匹配 `vX.Y.Z` | Developer ID 签名通过后用官方 arm64 ZIP 原地更新 | 按版本解析 GitHub 正式版说明 |
| Homebrew | 由 `keithxc/tap/deskport` 收据和安装路径匹配 | 沿用 Brew 更新，保留 cask 安装的命令行入口 | 同一份 GitHub 正式版说明 |

## 旧包与候选版本

- 正式版 0.2.0、0.7.8、2.9.3、2.9.4，以及 0.1.14 的独立公证 ZIP，均使用 Team ID `NP7DKCZ56N`。同版本的早期普通 ZIP 可能有不同签名。实查 0.1.1 和 0.1.14 普通 ZIP 均从 Team `84CKA73GYK` 签出。它们仍可检测更新，现有 Team 校验会拒绝跨团队的一键替换。 [0.1.14 发布说明](https://github.com/keithxc/deskport/releases/tag/v0.1.14)
- 发布记录中的 macOS RC 为 0.7.0-rc.1、0.7.0-rc.2 和 0.7.2-rc.1。三个实际 ZIP 都用相同 Bundle ID，包内两个版本字段都为无后缀的 0.7.0 或 0.7.2，Team ID 为 `NP7DKCZ56N`。这些 RC 的内置检查读取 GitHub 最新正式版，Duo 沿用这条升级路径。 [0.7.0 RC 更新实现](https://github.com/keithxc/deskport/blob/v0.7.0-rc.2/app/backend/autoupdatechecker.cpp#L45) · [0.7.2 RC 更新实现](https://github.com/keithxc/deskport/blob/v0.7.2-rc.1/app/backend/autoupdatechecker.cpp#L45)
- GitHub 规则只选择完整的 macOS arm64 ZIP，接受发布方用过的 `-rN` 再打包后缀。安装时复用现有 GitHub 摘要检查和签名、Bundle ID、架构及 macOS 版本校验。 [0.7.4 再打包](https://github.com/keithxc/deskport/releases/tag/v0.7.4) · [2.9.4 发布说明](https://github.com/keithxc/deskport/releases/tag/v2.9.4)

## 跨版本辅助程序兼容

0.4.5 之前，运行中的 DeskPort 只有收到显示辅助程序回传的 `displayId` 才开始共享。0.4.5 起，辅助程序先报告就绪，等待申请显示工作区。跨过这个版本边界时，Duo 在安装前和实际交换前确认同路径的旧版进程已经退出，避免旧界面启动不兼容的新辅助程序。需要管理员授权的旧副本走手动更新，避免用户等待授权时重新启动旧版。0.4.5 起的一键更新沿用原位替换与重启。 [旧版启动逻辑](https://github.com/keithxc/deskport/blob/v0.4.2/app/backend/hostmanager.cpp#L127) · [0.4.5 就绪处理](https://github.com/keithxc/deskport/blob/v0.4.5/app/backend/hostmanager.cpp#L84) · [0.4.5 辅助程序](https://github.com/keithxc/deskport/blob/v0.4.5/host/macos/display-helper.m#L331)

## VM 验证

在 Apple Silicon macOS 27.2（26B123）VM 用 Developer ID 签名的 Duo Release CLI 验证。

- 运行中的 0.2.0 跳过安装并提示先退出，原进程和磁盘文件保持原样。退出后，`duo install --yes --json` 下载官方 2.9.4 ZIP（96,440,540 字节），返回 `applied: true`。严格签名校验通过，复查显示最新。
- 将 0.2.0 放到需要管理员权限的目录后，`duo check` 返回 `route: manual`，CLI 提示先退出并从发布页安装，版本保持 0.2.0。安装测试另外验证了应用在下载后启动时仍会在交换前被拒绝，以及需要管理员权限时不会启动特权安装。
- 空闲的 2.9.3 仍可原地更新到 2.9.4，更新返回 `applied: true`。旧进程在交换后仍运行。该次测试的 DeskPort 窗口不可见，`duo restart` 保留旧进程并提示通过菜单退出。测试期间未启用共享。
- 0.7.2-rc.1 实包检测到 2.9.4 正式版。0.1.14 普通 ZIP 也检测到 2.9.4，实际替换被不同签名团队拦下，磁盘上的版本仍为 0.1.14。
- 用 Homebrew 7.0.15 从官方 tap 安装了 2.9.4，检查了 `INSTALL_RECEIPT.json` 的 tap 和命令行链接。Duo 对这份应用返回 `source: Homebrew` 和 `up-to-date`。完成后移除测试 cask 和 tap。

## 夜扫覆盖

GitHub 检测、安装包检查和结构化日志由现有注册表枚举，标识为 `github:keithxc/deskport:stable`、`install:github:keithxc/deskport:stable` 和 `changelog:io.github.keithxc.DeskPort:-`。Homebrew cask 使用同一版本的同一个 ZIP，其所有权由本机收据验证。

在同一 VM，`duo verify --only io.github.keithxc.DeskPort --samples` 的 GitHub 和 changelog 检查 2/2 通过，解析出 27 个有效正式版日志条目。`duo verify-install --only io.github.keithxc.DeskPort --full` 首次观察 1/1 通过，检查官方 2.9.4 ZIP 的签名、Bundle ID、arm64、macOS 26.0 和版本字段。
