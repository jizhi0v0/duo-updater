# KeyCastr

> 2026-12-10 · S+C · 官网直装

## 官网正式版

- [旧版 0.11.0](https://github.com/keycastr/keycastr/releases/download/v0.11.0/KeyCastr.app.zip)和[当前版 0.11.1](https://github.com/keycastr/keycastr/releases/download/v0.11.1/KeyCastr.app.zip)均为 Apple Silicon 可运行的实包，应用 ID 为 `io.github.keycastr`，Developer ID Team 为 `68TUCLNAPS`。两个实包均通过严格代码签名和 Gatekeeper 公证检查。
- 两个版本使用同一个 [Sparkle appcast](https://keycastr.github.io/appcast.xml)和同一 EdDSA 公钥。

## 历史与实测

在 Apple Silicon macOS 27.3 上，`channel-verify` 从 0.11.0（0.11.0）检出 0.11.1（0.11.1），当前版显示已是最新。KeyCastr 的 appcast 不含更新说明。Duo 从官方 GitHub 的正式版本条目读取 Markdown 日志。

官网 0.10.5 样本使用同一 appcast、公钥和 Developer ID，仍可检测 0.11.1。

[0.9.6 ZIP](https://github.com/keycastr/keycastr/releases/tag/v0.9.6)是可在 Rosetta 下运行的 Intel 64 位包，标识为 `net.stephendeken.KeyCastr`，没有可用代码签名。它原先使用的 HTTP feed 在实测中未返回可用更新。此副本通过项目的 GitHub 正式发行版检测，并从发布页手动安装。

## 夜扫覆盖

`sparkle:io.github.keycastr:stable` 登记官网正式版 feed 和实包内的 EdDSA 公钥。

`changelog:io.github.keycastr:stable` 检查 GitHub 正式版本日志。

`github:keycastr/keycastr:stable` 检查原 bundle ID 的检测来源。旧包规则无自动安装资产。
