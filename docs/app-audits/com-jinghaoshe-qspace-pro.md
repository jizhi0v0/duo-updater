# QSpace Pro

## 基本信息

- 官网直装版 bundle ID 为 `com.jinghaoshe.qspace.pro`，签名团队为 `6JAT6A85B6`。当前正式版 DMG 内含 arm64 和 x86_64，最低 macOS 10.15。
- [官网](https://qspace.awehunt.com/en-us/)与 [Homebrew qspace-pro](https://formulae.brew.sh/cask/qspace-pro) 分发同版的 Pro 应用。Homebrew 管理的正式版副本沿用现有归属规则。加入 Beta 后留在厂商更新路径，即使最初由 Homebrew 安装。
- [App Store QSpace](https://apps.apple.com/us/app/qspace/id1469774098) 的 bundle ID 为 `com.jinghaoshe.qspace`，沿用商店更新路径。两种版本各自列版本号。

## 覆盖矩阵

| 副本 | 检测 | 一键安装 | 结构化日志 |
|---|---|---|---|
| Pro Stable | 官网日志标为当前的正式版和同条目 DMG、SHA-256 | 未安装系统级 helper 的副本使用官方 DMG，检查摘要和签名 | 官网正式记录，使用 Pro 版本号 |
| Pro Beta | 厂商应用内检测 | 通过应用内更新器，官网日志没有可供校验的 Beta DMG 下载和摘要 | 官网 Beta 记录 |
| Mac App Store | 商店通用路径 | App Store | 本配方按 Pro bundle ID 匹配 |

## 覆盖清单

- 官网 release notes 把不同大版本列在同一产品的更新历史中。官网定价页仅列一套 [Pro 授权](https://qspace.awehunt.com/en-us/pricing.html)。实包 6.3.2/493、7.0.2/531 和 7.0.4/536 的 bundle ID 与 Team ID 相同，均通过严格代码签名和 Gatekeeper 公证。6.2.2 仍有官网下载链接，2.9.8、3.3.2、4.3.2 与 5.3.4 的同路径官方 DMG 已返回 404。仍在线的旧版本日志照常提供，较早包的签名身份未复查。跨旧签名更换由生产安装签名校验拒绝。
- [Beta 计划](https://qspace.awehunt.com/en-us/beta.html)从 2.9.8 起可在 **Settings → Version → Join the Beta App Program** 启用。官网称两轨共享账号与设置。Beta 退回正式版由应用内的切换按钮处理。

## 更新检测

[官方版本记录](https://qspace.awehunt.com/en-us/changelog.html)的 Pro 正式版标题标为 `section-title-current`。配方在同一个版本条目校验标题、同版本的官网 Pro DMG 链接和 SHA-256。当日页面的正式版为 7.0.4。Beta 计划偏好项为 `settings_join_beta_version`，Duo 据此把副本与正式版探针隔离。

主程序含独立的厂商更新接口。官网 Beta 日志写作 7.0.4.024，但页面没有 Beta 包或 bundle build 字段，无法确认该数字等同于实包的 `CFBundleShortVersionString`。将日志版本直接与实际安装版本比较可能重复提示同一版本。因此 Beta 的版本检测、下载和切换留给厂商应用，Duo 提供 Beta 日志。

## Changelog

按带日期的 Pro 版本段读取正文，另有 MAS 版本号的小标题不作为 Pro 版本。保留每条 `[New]`、`[Improved]`、`[Fixed]` 等分类，排除图标标记为 MAS 专有的条目。Stable 只显示正式版本；Beta 显示厂商当前发布的 Beta 日志。

## 一键安装

正式版 7.0.4 DMG 的实测 SHA-256 与该版官网条目一致。DMG 直接包含 `QSpace Pro.app`。Finder 与 Stash Shelf Share 扩展随应用 bundle 分发。用于管理员文件操作的独立 `com.jinghaoshe.qspace.pro.helper` 随主程序提供副本，应用在请求管理员操作时自行校验和连接 helper。安装门禁检查厂商 SMJobBless 的 `/Library/PrivilegedHelperTools/com.jinghaoshe.qspace.pro.helper` 和 `/Library/LaunchDaemons/com.jinghaoshe.qspace.pro.helper.plist`。任一路径已存在或无法确认时，版本检测继续，更新交由厂商应用处理。Beta 通过应用内更新器下载。

2026-12-05 在 Apple Silicon macOS 27.2 VM 中，7.0.2 和 6.3.2 均通过一键升级至 7.0.4/536。签名、公证及最新状态通过。用临时文件占位模拟独立 helper 时，CLI 正确拒绝一键并保留 7.0.2。VM 激活页限制了工作区、扩展和真实管理员操作的验收。通过已确认的厂商偏好检查 Beta 选轨，Beta 日志可读且无正式版更新提示。

## 夜扫覆盖

- `vendor:com.jinghaoshe.qspace.pro:stable`，和日志 `changelog:com.jinghaoshe.qspace.pro:stable`、`changelog:com.jinghaoshe.qspace.pro:beta`，由 `duo verify --only com.jinghaoshe.qspace.pro` 枚举。Stable 另由 `duo verify-install --only com.jinghaoshe.qspace.pro` 取实际下载并查身份。
- Beta 的公开日志可读，缺实包版本映射及公开 Beta 下载和摘要，夜扫版本探针及安装包字节仅覆盖 Stable。商店版使用独立 bundle ID 和商店渠道。
- 2026-12-05 实跑通过 Stable 版本与完整 DMG 检查，两个轨道的结构化日志检查也通过。

## 如何复验

在 Apple Silicon macOS 上以 `channel-verify` 对旧正式版、当前正式版和应用内切换 Beta 后的真实 bundle 检查版本、轨道及 changelog。正式版一键路径使用待验证提交构建的 CLI，对 7.0.2 或 6.3.2 执行 `duo install com.jinghaoshe.qspace.pro --yes`，换包后核对签名、工作区与管理员操作。
