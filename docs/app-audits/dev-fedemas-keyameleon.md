# Keyameleon

## 基本信息

- [Awesome Mac 条目](https://github.com/jaywcjlove/awesome-mac/blob/4e5760924b383a687951d89e1560ad8babdd4850/README.md#L1451) · [厂商仓库](https://github.com/mastro993/keyameleon)
- Bundle ID `dev.fedemas.keyameleon`，签名团队 `B5A7CF67KF`。
- 观测版本为 0.9.0（build 0.9.0） → 0.10.0（build 0.10.0）。两份官方包的 ID 和签名团队相同。

## 更新检测

0.1.0 声明的 GitHub 资产已返回 HTTP 404。只在稳定版 ID 与完整旧地址同时匹配时使用当前 Pages 地址，密钥沿用实包。

正式直装包使用 Sparkle，按 appcast 选择适合此系统的版本。当前 [Sparkle appcast](https://mastro993.github.io/keyameleon/appcast.xml) 给出签名更新包。改动前，0.9.0 已能由 Sparkle 检测到 0.10.0。旧版 0.1.0 的请求返回 HTTP 404。

## 覆盖矩阵

| 直装版本 | Sparkle | MyGo | GitHub | VendorProbe | 更新说明 |
|---|---|---|---|---|---|
| 0.9.0 | ✓ 一键 | — | — | — | GitHub 正式版 |
| 0.1.0 | ✓ 一键 | — | — | — | GitHub 正式版 |

更早抽查 [0.1.0（build 0.1.0）](https://github.com/mastro993/keyameleon/releases/tag/v0.1.0)，Bundle ID 相同。签名团队相同，主程序架构为 `x86_64 arm64`。旧包声明的地址为 `https://github.com/mastro993/Keyameleon/releases/latest/download/appcast.xml`。

[发行列表](https://github.com/mastro993/keyameleon/releases)的 23 条记录均未标为预发布。更新历史从[正式发布正文](https://api.github.com/repos/mastro993/keyameleon/releases?per_page=40)提取，标签须匹配 `^v([0-9]+(?:\.[0-9]+)+)$`。只验收正式直装路径。商店收据与包管理器的归属判断沿用原逻辑，未对这些来源做实装承诺。

主程序为 `x86_64 arm64`。新版声明最低 macOS 26.0。Duo 支持的 macOS 15 主机不能直接使用这个目标版本。

## 一键安装

使用公开正式版的 [Keyameleon-0.10.0.dmg](https://github.com/mastro993/Keyameleon/releases/download/v0.10.0/Keyameleon-0.10.0.dmg)（10,578,684 字节）。按包内公钥验证 Sparkle 的 Ed25519 签名，安装后另核对签名团队与公证。

### 增量更新与已停放整包

客户端使用支持增量更新的 Sparkle。本次 appcast 新版没有列出补丁。Duo 在两轮中均下载了整包。

检查了本次运行在可读的应用缓存、容器与支持目录中写入的候选归档，点击更新前未发现可复用的整包。未主动预置厂商更新包，未新增 `SelfUpdaterStash` 读取逻辑。

## Changelog

改动前，0.9.0 没有更新说明。本次从 GitHub 正式版正文解析出 23 个版本。

```text
changelog pane  recipe changelog:dev.fedemas.keyameleon:stable: 23 entries; newest 0.10.0: 6 items, headings ["New Features", "Bug Fixes", "Changelog"]; first items ["Add per-app input source assignments ([#", "fix(persistence): import the legacy stor", "fix(dev): debug builds get their own ide"]
```

## 夜扫覆盖

`duo verify` 通过 `changelog:dev.fedemas.keyameleon:stable`、`feed:dev.fedemas.keyameleon`。`duo verify-install --full` 通过 `install:sparkle:dev.fedemas.keyameleon:stable`。

## 历史与实测

在 macOS 27.2 的 Apple Silicon VM 中，签名 Release CLI 通过 `sparkle` 原位更新。关闭时安装耗时 4.05 秒，未启动应用，复扫为最新，恢复后核对了旧版本、build、签名和原地址。运行时安装耗时 3.65 秒，旧进程保留到执行 `duo restart`。旧路径下记录的 1 个进程均退出，新进程从原路径启动并保持至少 10 秒，版本未回退。

在 macOS 27.3 上用签名版工作台复验了三种状态。关闭时点击更新后保持关闭。运行中开启自动重启时，新进程完成启动。禁用自动重启时，旧进程仍在，点击「重新启动」才切换到新版。三个场景均核对了备份。

另以 0.1.0（build 0.1.0）重复两轮 CLI 和三个工作台场景，更新前由 Sparkle 提供 0.10.0，落盘后由 Sparkle 复扫。

0.5.0 已声明现用地址。开发版有独立的 .development 标识，不纳入此次迁移。

## 如何复验

从[旧版发行页](https://github.com/mastro993/keyameleon/releases/tag/v0.9.0)取 `Keyameleon-0.9.0.dmg`，与[目标版](https://github.com/mastro993/keyameleon/releases/tag/v0.10.0)的 `Keyameleon-0.10.0.dmg` 运行 `check-bundle.sh --diff`。用 `channel-verify <旧版.app> --expect stable` 核对版本源与说明，再按[验收步骤](../../verify/awesome-mac-20261230/README.md)执行更新和恢复。[分项结果](../../verify/awesome-mac-20261230/receipts.json)按 Bundle ID 与版本列出。
