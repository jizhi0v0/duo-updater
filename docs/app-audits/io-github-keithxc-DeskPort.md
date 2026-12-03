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

## VM 验证

待记录。

## 夜扫覆盖

GitHub 检测、安装包检查和结构化日志由现有注册表枚举，标识为 `github:keithxc/deskport:stable`、`install:github:keithxc/deskport:stable` 和 `changelog:io.github.keithxc.DeskPort:-`。Homebrew cask 使用同一版本的同一个 ZIP，其所有权由本机收据验证。
