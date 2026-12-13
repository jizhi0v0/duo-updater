# TINKER

## 覆盖清单

桌面工具箱。上游[打包配置](https://github.com/liriliri/tinker/blob/master/script/pack.mjs)为 macOS arm64 选择
`TINKER-latest`，与 Intel 版分开。直装包有 `app-update.yml`，但
[`TINKER-latest-mac.yml`](https://release.liriliri.io/TINKER-latest-mac.yml) 实测 HTTP 404，
`feed-discover` 在 3.6.0 上报告 `electronManifestUnreachable`。
[官方发布页](https://github.com/liriliri/tinker/releases)有每版独立的 arm64 DMG，按产品名区分同一开发者的其他工具。
包内四个 Electron 子应用为 Helper，不把它们识别为独立产品。

最早的 0.1.0 实包已有相同 ID 和 Team，严格验签及公证通过。

本次核对 [GitHub Releases](https://github.com/liriliri/tinker/releases) 共 65 条，未见标为预发布的 Mac DMG。
直接下载的 `io.liriliri.tinker` 使用正式轨，完整匹配 `v` 加点分数字，不把带 beta 或 RC 后缀的标签识别为正式版。
有商店收据或包管理器归属的副本沿用现有来源优先级。

## 一键安装和夜扫

- 发布目标是公开正式版，非设备灰度分配。选择 `TINKER-3.7.0-mac-arm64.dmg`，arm64，实测最低系统 10.13。
- 3.6.0 → 3.7.0 的 short version 和 build 各自相等，均通过严格签名和公证，Team 为 `6V6J76BLR9`。
- 实包 SHA-256 与 GitHub 公布的摘要一致，3.7.0 为 `465c662732d1384401f1634c21ec55b6376edec04cd815a22c5a5b6cadb6c38a`。
- GitHub 规则由夜扫直接枚举，版本与整包分别是 `github:liriliri/tinker:stable` 和 `install:github:liriliri/tinker:stable`。
- Duo 直接下载完整 DMG。发布页没有为这条路径提供差分包，不复用应用自更新器的缓存。

## 历史与实测

### Changelog

2026-12-13，真实 `TINKER-3.6.0-mac-arm64.dmg` 经 `channel-verify --expect stable` 命中 GitHub，
提示升级至 3.7.0。发布说明为普通列表，没有独立章节标题。

```text
changelog pane  source structured: 1 entries; newest 3.7.0: 3 items, headings []; first items ["feat: add icon maker", "feat: improve ai provider configuration", "feat: appimage support"]
```

## VM 升级验证

2026-12-13 至 14 日，Apple Silicon macOS 27.2，签名 Release CLI，3.6.0 → 3.7.0。
关闭应用时 `duo check` 提示更新，`duo install` 完成后仍未运行，再查已是最新。
重新装回旧包，启动后升级，通过 `duo restart` 更换进程，观察 10 秒未回退。两轮均保留旧版备份，新版严格验签与公证通过。

运行轮在本应用的缓存和支持目录中未发现新增的大于 8 MiB 的安装包。实测本轮下载 142,044,648 字节，不复用Electron 自更新缓存。
