# Pika

## 覆盖

| 副本 | 检测 | 一键安装 | 结构化日志 |
|---|---|---|---|
| 官网 0.0.1–0.0.7 | 厂商写在程序中的正式版 Sparkle 地址，随版本补全 | 官方 DMG，核对包内公钥、Ed25519 签名和应用签名身份 | 正式版 appcast 的公开条目及三级标题 |
| 官网 0.0.8-beta1 起，含已安装的 Beta 包 | `betaUpdates` 默认为关闭。开启时改读同时发布正式版和预发布版的 Beta appcast | 两个选项均以程序内的公钥验证 appcast 所列 DMG 的 Ed25519 签名，并核对同一 Developer ID。Beta 可以收到更新的正式版 | 随同一偏好选取 appcast，保留各版本的三级标题 |
| Homebrew `pika` 和 `pika@beta` | 两个 cask 当前分发同一官网包。正式 cask 的副本开启 Beta 时可由应用 feed 接手，用户明确选择仅 Homebrew 时仍尊重该选择。Beta cask 自身跟踪同一混合 feed，保留 Beta 渠道及对应日志 | 沿用相应来源的安装路径 | 同一官网发布记录 |
| Mac App Store 版本 | Apple 的商品 ID `6739170421`，共享 `com.superhighfives.Pika`。商店构建不包含 Sparkle 公钥，继续由商店识别及更新 | Mac App Store | Mac App Store 版本历史 |

现行两个 appcast 都未设置 `sparkle:channel` 标签，稳定与测试条目由不同 URL 的列表内容区分。测试包的短版本包含 `-beta` 后缀，厂商按用户选项选 feed。稳定发布同时提供完整 DMG 和适用旧 build 的增量。

[官方 GitHub 发布列表](https://github.com/superhighfives/pika/releases) · [正式版 appcast](https://superhighfives.com/releases/pika) · [Beta appcast](https://superhighfives.com/releases/pika/betas) · [当前偏好实现](https://github.com/superhighfives/pika/blob/2.1.1/Pika/Constants/Constants.swift) · [Mac App Store](https://apps.apple.com/us/app/pika/id6739170421) · [Homebrew 正式 cask](https://formulae.brew.sh/cask/pika) · [Homebrew Beta cask](https://formulae.brew.sh/cask/pika@beta)

## 历史与实测

2026-12-10 抽查官方包 0.0.1/1、0.0.3/3、0.0.7/7、0.0.8-beta1/8、0.0.8/11、0.0.10/18、2.0.0/105、2.1.0-beta1/116、2.1.0/117 与 2.1.1/119。均为 universal，同一 bundle ID、Developer ID Team `TGHU37N6EX`，严格签名与 Gatekeeper 公证检查通过。早期样本的 appcast URL 由应用程序设置，包内没有 `SUFeedURL`。公开源码显示 0.0.7 仍固定使用正式地址，0.0.8-beta1 已使用与当前版相同的 Beta 选项。用相同公钥验证了 0.0.1、0.0.3、0.0.10、2.1.0-beta1、2.1.0 和 2.1.1 官方 DMG 的 Ed25519 签名。商店元数据和官方构建配置已核对，商店副本未做实际安装验证。

Apple Silicon Mac 上，生产 `channel-verify` 检出 0.0.1、0.0.10、2.1.0-beta1 和 2.1.0 可更新到 2.1.1，2.1.1 显示已是最新。正式源显示 36 版结构化日志。用同一验证器的进程内测试输入代替偏好读值，通过官方实包核对两条路径，测试输入仅存在于验证进程。打开测试偏好后，0.0.7 仍走正式源，0.0.8-beta1、0.0.10、2.1.0-beta1 和 2.1.1 走 Beta 源。2.1.0-beta1 关闭测试偏好后回到正式源。Beta 日志显示最近 40 版，两条路径均保留 2.1.1 的 `Updates and bug fixes` 标题。

2026-12-10 在 Apple Silicon macOS 27.2（26B123）VM 使用提交 `a8420d7b4` 的签名 Release CLI 实装。对同一份 2.1.0，通过 macOS 偏好域写入并切换 `betaUpdates`，独立启动的生产验证器分别读到正式地址和以 `/betas` 结尾的地址。正式日志显示 36 版，Beta 日志显示最近 40 版，最新条目均保留 `Updates and bug fixes` 标题和 3 条内容。

| 官网安装起点 | VM 实装到 2.1.1/119 的结果 |
|---|---|
| 2.1.0/117，正式源，应用运行中 | 下载 184,882 字节增量包并完成换包。随后执行 `duo restart`，新主进程在 10 秒后仍运行 |
| 2.1.0-beta1/116，Beta 开启 | Beta 源提供正式版 2.1.1，完整 DMG 原地升级成功 |
| 0.0.8-beta1/8，Beta 开启 | 包内未声明 feed，按偏好选中 Beta 源。CLI 的无人值守安装保留旧包，在终端确认跨主版本后升级成功 |
| 0.0.1/1，Beta 开启 | 该版固定使用正式源，在终端确认跨主版本后升级成功 |

四次换包后均复查为最新，严格代码签名、Team `TGHU37N6EX` 和 Gatekeeper 公证校验通过。Homebrew 两个 cask 的来源选择由生产检查器回归测试覆盖。

## 夜扫覆盖

正式与 Beta 的公开目标分别是 `sparkle:com.superhighfives.Pika:stable`、`sparkle:com.superhighfives.Pika:beta`。早期与当前官网副本共享这两个地址、公钥和完整 DMG。偏好绑定目标为 `feed:com.superhighfives.Pika:stable` 和 `feed:com.superhighfives.Pika:beta`，版本说明目标为 `changelog:com.superhighfives.Pika:stable` 和 `changelog:com.superhighfives.Pika:beta`。公开 Beta feed 当前最新是 2.1.1 正式包，目标检查它目前提供的完整包，实际 Beta 样本为 2.1.0-beta1。

同一 VM 的签名 CLI 实跑两条 feed 和两条日志检查，4 项全部通过。两条安装包监控均实际下载了 2.1.1 DMG，并通过签名和应用身份检查，结果无警告和跳过。
