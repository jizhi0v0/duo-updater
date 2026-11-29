# Integrity

## 分发和更新渠道

| 副本 | 检测、一键升级和更新日志 |
|---|---|
| 官网免费 Integrity | 免费版页面的结构化元数据提供当前营销版本和滚动 DMG。使用现有 Developer ID 安装流程，换包前还须核对已签名包内的同一营销版本。官网下载页另列兼容旧系统的包。 |
| Mac App Store Integrity | 由 App Store 管理。 |
| Integrity Plus、Integrity Pro、Scrutiny | 独立发行的其他产品，免费版配方仅匹配 `com.peacockmedia.integrity`。厂商共用部分发布说明，日志保留原有条目标注，跳过标记为其他版本独享的发布标题。 |
| Homebrew `integrity` | Cask 指向同一官网 DMG，由已有 Homebrew 所有权策略处理。 |

[免费版下载](https://peacockmedia.software/mac/integrity/free.html) · [各版本对照](https://peacockmedia.software/mac/integrity/) · [发布记录](https://peacockmedia.software/mac/integrity/version_history.html)

## 历史与实测

2026-11-29 在 Apple Silicon macOS 27.2 VM 核对官网三个包。实际包内营销版本为 10.4.13、12.10.2 和 12.13.1，均为 universal、ID 为 `com.peacockmedia.integrity`、Team 为 `L2D93H338X`。三者均通过严格签名和 Gatekeeper 公证，均未声明 `SUFeedURL`。可用的 12.10.2 历史镜像文件名为 `integrity12103.dmg`，以包内版本为准。

签名 Release CLI 用官网滚动 DMG 将 12.10.2/12.10.20 原地升至 12.13.1/12.13.10，安装后复查为最新。

## 夜扫覆盖

- `vendor:com.peacockmedia.integrity:stable` 检查免费版当前版本。
- `install:vendor:com.peacockmedia.integrity:stable` 检查正式 DMG 的下载和签名身份。
- `changelog:com.peacockmedia.integrity:-` 检查厂商发布记录。
