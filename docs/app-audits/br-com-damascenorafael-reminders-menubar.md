# Reminders MenuBar

> 2026-12-10 · S · 官网正式版

## 分发与更新

[旧版 2.1.1](https://github.com/DamascenoRafael/reminders-menubar/releases/download/v2.1.1/reminders-menubar.zip)和[当前版 2.2.0](https://github.com/DamascenoRafael/reminders-menubar/releases/download/v2.2.0/reminders-menubar.zip)的 Bundle ID 为 `br.com.damascenorafael.reminders-menubar`，Team 为 `3398VKLH28`。Apple Silicon 真包使用同一个 [Sparkle appcast](https://raw.githubusercontent.com/DamascenoRafael/reminders-menubar/master/appcast.xml)与 EdDSA 公钥，两个版本均通过严格代码签名与 Gatekeeper 公证检查。

[厂商 GitHub](https://github.com/DamascenoRafael/reminders-menubar)发布通用 ZIP。实包含启动用的后台 launcher。

## 实测

Apple Silicon macOS 27.3 的生产来源链通过 Sparkle 将 2.1.1（2.1.1）检测为可升级到 2.2.0（2.2.0），并判定当前版已是最新。原生更新日志2.2.0 显示 11 条分版本内容。

官网 2.0.0 ZIP 样本使用相同的应用 ID、Team、feed 和公钥，生产来源链检测到 2.2.0。

## 夜扫覆盖

`sparkle:br.com.damascenorafael.reminders-menubar:stable` 登记从官网实包读取的正式版 feed 和 EdDSA 公钥。
