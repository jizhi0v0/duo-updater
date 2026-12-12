# Clash Mi

## 更新检测与渠道

[上游发行记录](https://github.com/KaringX/clashmi/releases) 使用四段版本。直装版的短版本只有前三段，构建号给出第四段。以完整版本查询对应的 v 开头标签，由 prerelease 判轨。正式版跟进正式发行，预览版可升级至更新的预览或转入正式版。两个渠道使用同一 ID `com.nebula.clashmi`。商店与 TestFlight 不拼接版本，保留原有管理路径。

## 历史与实测

2026-12-12 Apple Silicon macOS 27.2 VM 验证 [1.0.33.1905](https://github.com/KaringX/clashmi/releases/tag/v1.0.33.1905)、[1.0.34.2002](https://github.com/KaringX/clashmi/releases/tag/v1.0.34.2002) 和 [1.0.34.2003](https://github.com/KaringX/clashmi/releases/tag/v1.0.34.2003) 三份 universal DMG。Team 为 `TNPM9PFX3W`，SHA-256 与 GitHub 一致，严格验签和 Gatekeeper 通过。原先均无来源。接入后 VM 检测旧正式版 1905 和预览版 2002 均可升至正式版 2003，新包显示最新。

## Changelog

按 GitHub 发布的正式与预览状态解析，预览历史包含转正版本。VM 实测正式历史 9 版，预览历史 20 版，当前版 2 条。

## 一键安装与夜扫

使用上游完整的 macOS universal DMG，未选同版 PKG，未发现差分。版本检查为 `github:KaringX/clashmi:stable` 和 `github:KaringX/clashmi:beta`，日志为 `changelog:com.nebula.clashmi:stable` 和 `changelog:com.nebula.clashmi:beta`。整包夜扫 `install:github:KaringX/clashmi:stable` 和 `install:github:KaringX/clashmi:beta` 均通过，当前均为 1.0.34.2003。

签名 Release CLI 实测 1905 在关闭和运行时均成功升级至 2003，重启后复检为最新。另将关闭的预览版 2002 升至 2003。三个副本均验证了备份、Team、严格验签与公证。
