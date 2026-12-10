# Reminders MenuBar

> 2026-12-10 · S · 官网正式版

## 分发与更新

[旧版 2.1.1](https://github.com/DamascenoRafael/reminders-menubar/releases/download/v2.1.1/reminders-menubar.zip)和[当前版 2.2.0](https://github.com/DamascenoRafael/reminders-menubar/releases/download/v2.2.0/reminders-menubar.zip)的 Bundle ID 为 `br.com.damascenorafael.reminders-menubar`，Team 为 `3398VKLH28`。Apple Silicon 真包使用同一个 [Sparkle appcast](https://raw.githubusercontent.com/DamascenoRafael/reminders-menubar/master/appcast.xml)与 EdDSA 公钥，两个版本均通过严格代码签名与 Gatekeeper 公证检查。

[厂商 GitHub](https://github.com/DamascenoRafael/reminders-menubar)发布通用 ZIP。实包含启动用的后台 launcher。

## 历史与实测

Apple Silicon macOS 27.3 的生产来源链通过 Sparkle 将 2.1.1（2.1.1）检测为可升级到 2.2.0（2.2.0），并判定当前版已是最新。原生更新日志的 2.2.0 条目含 11 项。

官网 2.0.0 ZIP 样本使用相同的应用 ID、Team、feed 和公钥，生产来源链检测到 2.2.0。

[1.25.0 ZIP](https://github.com/DamascenoRafael/reminders-menubar/releases/tag/v1.25.0)的应用 ID 和 Team 与现版一致，包内没有 Sparkle feed 或 EdDSA 公钥。Duo 为这类旧包补用厂商正式版 feed，安装仍通过 Developer ID、Team 和应用标识核验。

[1.10.1](https://github.com/DamascenoRafael/reminders-menubar/releases/tag/v1.10.1)使用旧标识 `br.com.damascenorafael.reminders-menu-bar`。[1.16.0](https://github.com/DamascenoRafael/reminders-menubar/releases/tag/v1.16.0)更换了标识与偏好域。旧标识副本从 GitHub Releases 检测更新，用户从厂商发布页手动安装。

## 夜扫覆盖

`sparkle:br.com.damascenorafael.reminders-menubar:stable` 登记从官网实包读取的正式版 feed 和 EdDSA 公钥。 `duo verify-install --full --only br.com.damascenorafael.reminders-menubar` 已验证正式版完整归档的 EdDSA 签名、应用标识及 Team。

`feed:br.com.damascenorafael.reminders-menubar` 检查用于旧包的同一公开 feed。`sparkle:br.com.damascenorafael.reminders-menubar:stable:legacy-no-key` 核验该路径提供的安装包身份。

旧标识另由 `github:DamascenoRafael/reminders-menubar:stable` 对应的 GitHub 规则监控版本。
