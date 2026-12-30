# Perch

## 基本信息

- [Awesome Mac 条目](https://github.com/jaywcjlove/awesome-mac/blob/4e5760924b383a687951d89e1560ad8babdd4850/README.md#L1771) · [厂商仓库](https://github.com/asafofer/perch)
- Bundle ID `app.perch.mac`，从 0.4.0 起签名团队为 `76UF79PJ6A`。
- 观测版本为 0.5.5（build 1119） → 0.5.6（build 1123）。两份官方包的 ID 和签名团队相同。

## 更新检测

逐一比对了 [35 个正式版本](https://github.com/asafofer/perch/releases)的 ZIP、发布摘要、包内标识、更新地址、公钥和代码签名。0.4.5 及以前要求 macOS 26，从 0.4.6 起要求 macOS 15。所有样本的 Bundle ID 一致。

正式直装包使用 Sparkle，按 appcast 选择适合此系统的版本。当前 [Sparkle appcast](https://raw.githubusercontent.com/asafofer/perch-releases/main/appcast.xml) 给出签名更新包。改动前，0.5.5 已能由 Sparkle 检测到 0.5.6。

## 覆盖矩阵

| 直装版本 | Sparkle | MyGo | GitHub | VendorProbe | 更新说明 |
|---|---|---|---|---|---|
| 0.1.0、0.2.0、0.3.0 | 补充来源，手动更新 | — | — | — | GitHub 正式版 |
| 0.3.1 至 0.3.16 | 包内来源，手动更新 | — | — | — | GitHub 正式版 |
| 0.4.0 至 0.5.6 | ✓ 一键，实装起点为 0.4.0 和 0.5.5 | — | — | — | GitHub 正式版 |

[0.1.0](https://github.com/asafofer/perch/releases/tag/v0.1.0)、0.2.0 和 0.3.0 没有更新地址。旧规则在联网时返回 `unknown`。现在只给缺少地址的非商店副本补上当前 appcast，保留显式地址。

从 [0.3.1](https://github.com/asafofer/perch/releases/tag/v0.3.1) 开始，包内已有当前地址和公钥。到 [0.3.16](https://github.com/asafofer/perch/releases/tag/v0.3.16) 为止仍无 Team ID。实测旧规则在 0.3.16 上提供原位更新，下载后因新版出现 Team ID 而拒绝替换。公钥连续不能证明两份包的代码签名身份相同，按摘要安装也不能解决签名变化。

现在这 19 份早期副本都能检测到 0.5.6，`OneClickGate` 在下载前停止一键更新，CLI 会提示手动迁移。用户需先从[官方发行页](https://github.com/asafofer/perch/releases/latest)手动安装一次 [0.4.0](https://github.com/asafofer/perch/releases/tag/v0.4.0) 或更新版本。后续仍执行 Sparkle 签名、Team ID、公证和版本检查。

[发行列表](https://github.com/asafofer/perch/releases)的 35 条记录均未标为预发布。更新历史从[正式发布正文](https://api.github.com/repos/asafofer/perch/releases?per_page=40)提取，标签须匹配 `^v([0-9]+(?:\.[0-9]+)+)$`。只验收正式直装路径。商店收据与包管理器的归属判断沿用原逻辑，未对这些来源做实装承诺。

主程序为 `arm64`。新版声明最低 macOS 15.0。

## 一键安装

使用公开正式版的 [Perch-0.5.6.zip](https://github.com/asafofer/perch-releases/releases/download/v0.5.6/Perch-0.5.6.zip)（3,641,773 字节）。按包内公钥验证 Sparkle 的 Ed25519 签名，安装后另核对签名团队与公证。

### 增量更新与已停放整包

客户端使用支持增量更新的 Sparkle。本次 appcast 新版没有列出补丁。各次 CLI 升级均下载了整包。

检查了本次运行在可读的应用缓存、容器与支持目录中写入的候选归档，点击更新前未发现可复用的整包。未主动预置厂商更新包，未新增 `SelfUpdaterStash` 读取逻辑。

## Changelog

改动前，0.5.5 有 6 个结构化版本。本次从 GitHub 正式版正文解析出 35 个版本。

```text
changelog pane  recipe changelog:app.perch.mac:stable: 35 entries; newest 0.5.6: 1 items, headings []; first items ["Moving the mouse down Perch's menu bar m"]
```

## 夜扫覆盖

`duo verify` 通过 `changelog:app.perch.mac:stable` 和 `feed:app.perch.mac`。`duo verify-install --full` 通过 `install:sparkle:app.perch.mac:stable`。

## 历史与实测

在 macOS 27.2 的 Apple Silicon VM 中，签名 Release CLI 通过 `sparkle` 原位更新。关闭时安装耗时 3.87 秒，未启动应用，复扫为最新，恢复后核对了旧版本、build、签名和原地址。运行时安装耗时 2.81 秒，旧进程保留到执行 `duo restart`。旧路径下记录的 1 个进程均退出，新进程从原路径启动并保持至少 10 秒，版本未回退。

在 macOS 27.3 上用签名版工作台复验了三种状态。关闭时点击更新后保持关闭。运行中开启自动重启时，新进程完成启动。禁用自动重启时，旧进程仍在，点击「重新启动」才切换到新版。三个场景均核对了备份。

在 macOS 27.3 VM 逐份检查前 19 个正式版，确认 CLI 报告 `manual`，执行安装时跳过，原文件、目录编号和备份保持不变。工作台在 0.1.0 和 0.3.16 上显示 0.5.6 和 Sparkle 来源，英文界面的主操作为「Reveal in Finder」。这两份副本均未启动。断网时这 19 份副本均未生成安装计划。另从 0.4.0 和 0.5.5 升级到 0.5.6，复验了 CLI 两种更新和工作台关闭更新、自动重启和手动重启。见[各版签名、手动提示与升级结果](../../verify/awesome-mac-20261230/followup.json)。

Perch 自定义 Sparkle 界面并按 build 比较。新历史保留菜单高亮修复的正文，移除了重复摘要。

## 如何复验

从[旧版发行页](https://github.com/asafofer/perch/releases/tag/v0.5.5)取 `Perch.dmg`，与[目标版](https://github.com/asafofer/perch/releases/tag/v0.5.6)的 `Perch.dmg` 运行 `check-bundle.sh --diff`。用 `channel-verify <旧版.app> --expect stable` 核对版本源与说明，再按[验收步骤](../../verify/awesome-mac-20261230/README.md)执行更新和恢复。[分项结果](../../verify/awesome-mac-20261230/receipts.json)按 Bundle ID 与版本列出。
