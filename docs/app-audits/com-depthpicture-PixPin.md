# PixPin

## 覆盖矩阵

| 副本 | 版本检测 | 安装 | 日志 |
| --- | --- | --- | --- |
| 正式版 | 官网下载页的 macOS 安装包链接 | 官网 universal DMG | 正式版历史摘要 |
| Beta | 官网测试版索引首个版本文档内的 macOS 安装包链接 | 官网 universal DMG | 当前测试版系列的公开说明 |

两轨共用 Bundle ID `com.depthpicture.PixPin`、Team `N6RUM69A6S` 和同一用户配置。官网应用设置把版本通道写入 `PixPin/Config/PixPinConfig.json` 的 `System.Update.UpgradeMode.UpgradeType#s.mac`，其中 `v` 为 0 或 1。新配置默认正式版。Duo 按这个选择读取官方公开下载，不参与厂商按设备分批推送。 [正式下载](https://pixpin.cn/download/) · [正式日志](https://pixpin.cn/changelog/summary/) · [测试版说明](https://pixpin.cn/docs/beta-changelog/instructions)

## 夜扫覆盖

`vendor:com.depthpicture.PixPin:stable` 与 `vendor:com.depthpicture.PixPin:beta`，加两轨的 `install:` 和 `changelog:` 对应记录。Beta 的请求从厂商专门的测试版索引定位下载文档。

## 历史与实测

2026-12-08，3.6.7.0 正式版与 3.7.3.0 Beta 的真实包通过严格验签、公证，构建号均为 9090。VM 在 PixPin 设置中切换 Beta 后确认配置 `v: 1`，应用内直连检查与 Duo 都为 3.6.7.0 副本给出了 3.7.3.0 Beta。签名版 Duo CLI 原位升级后复检为最新。恢复正式版设置后，Duo 检查 3.6.7.0，已装的 3.7.3.0 不会降版。Homebrew 的 `pixpin` cask 同样跟随已确认的 Beta 选择，用户可为该副本明确选择仅使用 Homebrew。
