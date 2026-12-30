# Sweep

## 基本信息

- [Awesome Mac 条目](https://github.com/jaywcjlove/awesome-mac/blob/4e5760924b383a687951d89e1560ad8babdd4850/README.md#L1956) · [厂商仓库](https://github.com/amlun/sweep)
- Bundle ID `app.amlun.sweep`，签名团队 `Q359U4A83W`。
- 观测版本为 0.11.0（build 0.11.0） → 0.12.0（build 0.12.0）。两份官方包的 ID 和签名团队相同。

## 更新检测

Sweep 的 12 个 GUI 版本均发布 arm64 清单。应用更新密钥和清理规则更新密钥用途不同，目录只登记前者。

正式直装包从可执行文件提取 MyGo 地址和公钥，使用 Apple Silicon 清单。[MyGo 清单](https://github.com/amlun/sweep/releases/latest/download/update-darwin-arm64.json) 提供完整归档及其签名。改动前，0.11.0 已能由 MyGo 检测到 0.12.0。

## 覆盖矩阵

| 直装版本 | Sparkle | MyGo | GitHub | VendorProbe | 更新说明 |
|---|---|---|---|---|---|
| 0.11.0 | — | ✓ 一键 | — | — | GitHub 正式版 |

更早抽查 [0.1.0（build 0.1.0）](https://github.com/amlun/sweep/releases/tag/v0.1.0)，Bundle ID 相同。签名团队相同，主程序架构为 `arm64`。

[发行列表](https://github.com/amlun/sweep/releases)的 12 条记录均未标为预发布。更新历史从[正式发布正文](https://api.github.com/repos/amlun/sweep/releases?per_page=40)提取，标签须匹配 `^v([0-9]+(?:\.[0-9]+)+)$`。只验收正式直装路径。商店收据与包管理器的归属判断沿用原逻辑，未对这些来源做实装承诺。

主程序为 `arm64`。新版声明最低 macOS 12.0。

## 一键安装

使用公开正式版的 [sweep-0.12.0-darwin-arm64.tar.gz](https://github.com/amlun/sweep/releases/download/v0.12.0/sweep-0.12.0-darwin-arm64.tar.gz)（6,735,508 字节）。MyGo 使用嵌入的 Ed25519 公钥核验归档的 SHA-256 签名，另核对应用的签名团队和公证。

### 增量更新与已停放整包

客户端使用支持增量更新的 MyGo。当前 arm64 清单没有列出补丁。Duo 在两轮中均下载了整包。

检查了本次运行在可读的应用缓存、容器与支持目录中写入的候选归档，点击更新前未发现可复用的整包。未主动预置厂商更新包，未新增 `SelfUpdaterStash` 读取逻辑。

## Changelog

改动前，0.11.0 没有更新说明。本次从 GitHub 正式版正文解析出 12 个版本。

```text
changelog pane  recipe changelog:app.amlun.sweep:stable: 12 entries; newest 0.12.0: 1 items, headings []; first items ["Hide item details in the held-item confi"]
```

## 夜扫覆盖

`duo verify` 通过 `changelog:app.amlun.sweep:stable`、`mygo:app.amlun.sweep`。MyGo 走清单和签名校验，本次用真实安装核对下载及还原，未将其计为独立整包夜扫。

## 历史与实测

在 macOS 27.2 的 Apple Silicon VM 中，签名 Release CLI 通过 `vendor` 原位更新。关闭时安装耗时 4.07 秒，未启动应用，复扫为最新，恢复后核对了旧版本、build、签名和原地址。运行时安装耗时 4.23 秒，旧进程保留到执行 `duo restart`。旧路径下记录的 1 个进程均退出，新进程从原路径启动并保持至少 10 秒，版本未回退。

在 macOS 27.3 上用签名版工作台复验了三种状态。关闭时点击更新后保持关闭。运行中开启自动重启时，新进程完成启动。禁用自动重启时，旧进程仍在，点击「重新启动」才切换到新版。三个场景均核对了备份。

本次不执行清理或规则更新。初装 DMG 与 MyGo 提供的 tar.gz 分开核对。

## 如何复验

从[旧版发行页](https://github.com/amlun/sweep/releases/tag/v0.11.0)取 `Sweep-darwin-arm64.dmg`，与[目标版](https://github.com/amlun/sweep/releases/tag/v0.12.0)的 `Sweep-darwin-arm64.dmg` 运行 `check-bundle.sh --diff`。用 `channel-verify <旧版.app> --expect stable` 核对版本源与说明，再按[验收步骤](../../verify/awesome-mac-20261230/README.md)执行更新和恢复。[分项结果](../../verify/awesome-mac-20261230/receipts.json)按 Bundle ID 与版本列出。
