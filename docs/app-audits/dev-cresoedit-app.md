# CresoEdit

## 基本信息

- [Awesome Mac 条目](https://github.com/jaywcjlove/awesome-mac/blob/4e5760924b383a687951d89e1560ad8babdd4850/README.md#L441) · [厂商仓库](https://github.com/cresohq/cresoedit)
- Bundle ID `dev.cresoedit.app`，签名团队 `SR6LQ23Q64`。
- 观测版本为 4.5.0（build 4.5.0） → 4.6.0（build 4.6.0）。两份官方包的 ID 和签名团队相同。

## 更新检测

CresoEdit 通过包内的 sparkle.app 查询和安装更新，作为子进程按需调用。正式版的 ZIP 文件名标明 macOS 和 arm64。

正式直装包使用 Sparkle，按 appcast 选择适合此系统的版本。当前 [Sparkle appcast](https://raw.githubusercontent.com/cresohq/cresoedit/sparkle-feed/appcast.xml) 给出签名更新包。包内同时要求验证 appcast 本身的签名。改动前，4.5.0 已能由 Sparkle 检测到 4.6.0。

## 覆盖矩阵

| 直装版本 | Sparkle | MyGo | GitHub | VendorProbe | 更新说明 |
|---|---|---|---|---|---|
| 4.5.0 | ✓ 一键 | — | — | — | GitHub 正式版 |

更早抽查 [1.0.0（build 1.0.0）](https://github.com/cresohq/cresoedit/releases/tag/v1.0.0)，Bundle ID 相同，未签入可匹配的 Team ID。旧包的 Sparkle 公钥与当前公钥相同。实测能检测到 4.6.0。`--yes` 跳过跨主版本，单独拒绝会返回 `declined`。单独确认后，Duo 检测到新包出现开发者签名，无法证明与旧副本的签名连续性，拒绝替换。三次操作均未改动旧文件或生成备份。此类副本需手动安装一次已签名的正式版。

[发行列表](https://github.com/cresohq/cresoedit/releases)的 40 条记录均未标为预发布。更新历史从[正式发布正文](https://api.github.com/repos/cresohq/cresoedit/releases?per_page=40)提取，标签须匹配 `^v([0-9]+(?:\.[0-9]+)+)$`。只验收正式直装路径。商店收据与包管理器的归属判断沿用原逻辑，未对这些来源做实装承诺。

主程序为 `arm64`。新版声明最低 macOS 13.0。

## 一键安装

使用公开正式版的 [CresoEdit-v4.6.0-macOS-arm64.zip](https://github.com/cresohq/cresoedit/releases/download/v4.6.0/CresoEdit-v4.6.0-macOS-arm64.zip)（38,419,472 字节）。按包内公钥验证 Sparkle 的 Ed25519 签名，安装后另核对签名团队与公证。

### 增量更新与已停放整包

客户端使用支持增量更新的 Sparkle。本次 appcast 新版没有列出补丁。Duo 在两轮中均下载了整包。

检查了本次运行在可读的应用缓存、容器与支持目录中写入的候选归档，点击更新前未发现可复用的整包。未主动预置厂商更新包，未新增 `SelfUpdaterStash` 读取逻辑。

## Changelog

改动前，4.5.0 没有更新说明。本次从 GitHub 正式版正文解析出 40 个版本。

```text
changelog pane  recipe changelog:dev.cresoedit.app:stable: 40 entries; newest 4.6.0: 27 items, headings ["Highlights", "Features", "Fixes"]; first items ["**Agent chat in the terminal (Beta):** t", "**Calmer AI workspace:** chats keep a re", "**Talk and listen to your agents:** call"]
```

## 夜扫覆盖

`duo verify` 通过 `changelog:dev.cresoedit.app:stable`。`duo verify-install --full` 通过 `install:sparkle:dev.cresoedit.app:stable`。

## 历史与实测

在 macOS 27.2 的 Apple Silicon VM 中，签名 Release CLI 通过 `sparkle` 原位更新。关闭时安装耗时 5.73 秒，未启动应用，复扫为最新，恢复后核对了旧版本、build、签名和原地址。运行时安装耗时 8.34 秒，旧进程保留到执行 `duo restart`。旧路径下记录的 1 个进程均退出，新进程从原路径启动并保持至少 10 秒，版本未回退。

在 macOS 27.3 上用签名版工作台复验了三种状态。关闭时点击更新后保持关闭。运行中开启自动重启时，新进程完成启动。禁用自动重启时，旧进程仍在，点击「重新启动」才切换到新版。三个场景均核对了备份。

XML 只列最新构建，发布页另有编辑器与 CLI 变更。实测从空白编辑器退出，未保存文档可能触发退出确认。

## 如何复验

从[旧版发行页](https://github.com/cresohq/cresoedit/releases/tag/v4.5.0)取 `CresoEdit-v4.5.0-macOS-arm64.zip`，与[目标版](https://github.com/cresohq/cresoedit/releases/tag/v4.6.0)的 `CresoEdit-v4.6.0-macOS-arm64.zip` 运行 `check-bundle.sh --diff`。用 `channel-verify <旧版.app> --expect stable` 核对版本源与说明，再按[验收步骤](../../verify/awesome-mac-20261230/README.md)执行更新和恢复。[分项结果](../../verify/awesome-mac-20261230/receipts.json)按 Bundle ID 与版本列出。
