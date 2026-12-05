# Wox

## 覆盖

官网 ARM64 DMG 使用 `com.github.wox`。Wox 2.1.2-beta.1 起提供可选的更新轨道。Duo 读取厂商 SQLite 的 `wox_settings.ReleaseChannel`，跟随用户目录指针 `.userdata.location`，或应用包内的便携目录。旧版本与不存在渠道选择的副本使用正式清单。数据库无法读取时暂缓推断。

正式与 Beta 分别读取厂商维护的 `updater.json`、`updater.beta.json`。Beta 清单可在发布晋升后提供当前正式版。下载 URL 由清单版本和官方 ARM64 DMG 路径构造。Duo 校验严格签名、Team ID、bundle ID 和所报版本。

标准安装支持一键。有便携数据、指向包内的自定义数据目录，或数据目录指针无法判定时，Duo 保留版本检查并拒绝直接换包。回滚同样检查目标，防止用户更新后才启用便携模式。需要手动换包时，先将数据移到包外或备份。显式使用 Homebrew 管理的副本遵循现有 cask 路径。

## 更新日志

正式与 Beta 的结构化日志取自官方 GitHub 发布正文。正式轨忽略预发布，Beta 轨同时显示可晋升的正式发布。

## 历史与实测

2026-12-05 实查 2.5.0、2.5.1-beta.1 和 2.5.1 ARM64 DMG。三个包的短版本和构建版本均对应 tag，Team 为 `AGYCFD2ZGN`，严格签名和 Gatekeeper 公证检查通过。旧版 Duo 在 VM 中检查 2.5.0 时没有应答源。

Apple Silicon macOS 27.2 VM 通过签名 Release CLI 完成 2.5.0 → 2.5.1，以及在厂商数据库选择 Beta 后的 2.5.1-beta.1 → 2.5.1。两次均从关闭状态原地更新，之后在各自轨道复查为最新。结构化日志返回正式轨 14 条与 Beta 轨 20 条。固定便携目录拦住了一键，保留旧版本和测试文件。将配置指向 App 包内目录的 APFS 等价路径后，尝试恢复 Beta 备份被拒绝，已安装的 2.5.1 保持完整。测试结束后恢复数据目录配置。未实测运行中升级或需要管理员授权的换包。

## 夜扫覆盖

`duo verify` 枚举 `vendor:com.github.wox:stable`、`vendor:com.github.wox:beta`、`changelog:com.github.wox:stable` 和 `changelog:com.github.wox:beta`。`duo verify-install` 使用两个 VendorProbe ID 验证当前清单对应的 ARM64 DMG。

2026-12-05 当前轨道的在线检查与全部 ARM64 安装包检查通过。

[正式清单](https://raw.githubusercontent.com/Wox-launcher/Wox/master/updater.json) · [Beta 清单](https://raw.githubusercontent.com/Wox-launcher/Wox/master/updater.beta.json) · [官方发布](https://github.com/Wox-launcher/Wox/releases) · [厂商数据目录解析](https://github.com/Wox-launcher/Wox/blob/v2.5.1/wox.core/util/location.go)
