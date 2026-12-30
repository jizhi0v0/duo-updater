# VoxCarrel

## 基本信息

- [Awesome Mac 条目](https://github.com/jaywcjlove/awesome-mac/blob/4e5760924b383a687951d89e1560ad8babdd4850/README.md#L380) · [厂商仓库](https://github.com/gemglobalventures/voxcarrel)
- Bundle ID `app.voxcarrel.VoxCarrel`，签名团队 `5ZF26XH32Y`。
- 观测版本为 1.2.2（build 688） → 1.3.0（build 760）。两份官方包的 ID 和签名团队相同。

## 更新检测

正式 DMG 带有独立维护的 Sparkle 发布地址。厂商区分官方版和自行编译版，后者缺少官方更新器，不能据此补填正式版的源。

正式直装包使用 Sparkle，按 appcast 选择适合此系统的版本。当前 [Sparkle appcast](https://github.com/gemglobalventures/voxcarrel/releases/download/updates/appcast.xml) 给出签名更新包。改动前，1.2.2 已能由 Sparkle 检测到 1.3.0。

## 覆盖矩阵

| 直装版本 | Sparkle | MyGo | GitHub | VendorProbe | 更新说明 |
|---|---|---|---|---|---|
| 1.2.2 | ✓ 一键 | — | — | — | GitHub 正式版 |

更早抽查 [1.0.0（build 514）](https://github.com/gemglobalventures/voxcarrel/releases/tag/v1.0.0)，Bundle ID 相同。签名团队相同，主程序架构为 `x86_64 arm64`。另抽查 [0.1.0](https://github.com/gemglobalventures/voxcarrel/releases/tag/v0.1.0)。此包不具备可与目标匹配的签名团队，未通过公证核验，未启动或执行自动替换。

核对了[发行列表](https://github.com/gemglobalventures/voxcarrel/releases)的 56 条记录，其中 47 条标为预发布。更新历史从[正式发布正文](https://api.github.com/repos/gemglobalventures/voxcarrel/releases?per_page=40)提取，标签须匹配 `^v([0-9]+(?:\.[0-9]+)+)$`。只验收正式直装路径。商店收据与包管理器的归属判断沿用原逻辑，未对这些来源做实装承诺。

主程序为 `x86_64 arm64`。新版声明最低 macOS 15.0。

## 一键安装

使用公开正式版的 [VoxCarrel-1.3.0.zip](https://github.com/gemglobalventures/voxcarrel/releases/download/v1.3.0/VoxCarrel-1.3.0.zip)（54,060,059 字节）。按包内公钥验证 Sparkle 的 Ed25519 签名，安装后另核对签名团队与公证。

### 增量更新与已停放整包

客户端使用支持增量更新的 Sparkle。本次 appcast 新版没有列出补丁。Duo 在两轮中均下载了整包。

检查了本次运行在可读的应用缓存、容器与支持目录中写入的候选归档，点击更新前未发现可复用的整包。未主动预置厂商更新包，未新增 `SelfUpdaterStash` 读取逻辑。

## Changelog

改动前，1.2.2 没有更新说明。本次从 GitHub 正式版正文解析出 9 个版本。

```text
changelog pane  recipe changelog:app.voxcarrel.VoxCarrel:stable: 9 entries; newest 1.3.0: 32 items, headings ["What changed"]; first items ["**A page for every book.** Choose a book", "**Covers like books.** An upright cover ", "**Books move to their places.** In the c"]
```

## 夜扫覆盖

`duo verify` 通过 `changelog:app.voxcarrel.VoxCarrel:stable`。`duo verify-install --full` 通过 `install:sparkle:app.voxcarrel.VoxCarrel:stable`。

## 历史与实测

在 macOS 27.2 的 Apple Silicon VM 中，签名 Release CLI 通过 `sparkle` 原位更新。关闭时安装耗时 10.87 秒，未启动应用，复扫为最新，恢复后核对了旧版本、build、签名和原地址。运行时安装耗时 11.09 秒，旧进程保留到执行 `duo restart`。旧路径下记录的 1 个进程均退出，新进程从原路径启动并保持至少 10 秒，版本未回退。

在 macOS 27.3 上用签名版工作台复验了三种状态。关闭时点击更新后保持关闭。运行中开启自动重启时，新进程完成启动。禁用自动重启时，旧进程仍在，点击「重新启动」才切换到新版。三个场景均核对了备份。

原 appcast 未给出可显示的说明。版本化发布页列出安装步骤和 What changed，保留其中的实际功能变更。

## 如何复验

从[旧版发行页](https://github.com/gemglobalventures/voxcarrel/releases/tag/v1.2.2)取 `VoxCarrel-1.2.2.dmg`，与[目标版](https://github.com/gemglobalventures/voxcarrel/releases/tag/v1.3.0)的 `VoxCarrel-1.3.0.dmg` 运行 `check-bundle.sh --diff`。用 `channel-verify <旧版.app> --expect stable` 核对版本源与说明，再按[验收步骤](../../verify/awesome-mac-20261230/README.md)执行更新和恢复。[分项结果](../../verify/awesome-mac-20261230/receipts.json)按 Bundle ID 与版本列出。
