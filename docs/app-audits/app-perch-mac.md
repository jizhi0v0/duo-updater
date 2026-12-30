# Perch

## 基本信息

- [Awesome Mac 条目](https://github.com/jaywcjlove/awesome-mac/blob/4e5760924b383a687951d89e1560ad8babdd4850/README.md#L1771) · [厂商仓库](https://github.com/asafofer/perch)
- Bundle ID `app.perch.mac`，签名团队 `76UF79PJ6A`。
- 观测版本为 0.5.5（build 1119） → 0.5.6（build 1123）。两份官方包的 ID 和签名团队相同。

## 更新检测

0.1 到 0.3 的抽样包没有可验证的发布团队。0.4.0 已内置当前地址和密钥。旧版要求 macOS 26，现用构建的最低系统按包内声明判断。

正式直装包使用 Sparkle，按 appcast 选择适合此系统的版本。当前 [Sparkle appcast](https://raw.githubusercontent.com/asafofer/perch-releases/main/appcast.xml) 给出签名更新包。改动前，0.5.5 已能由 Sparkle 检测到 0.5.6。

## 覆盖矩阵

| 直装版本 | Sparkle | MyGo | GitHub | VendorProbe | 更新说明 |
|---|---|---|---|---|---|
| 0.5.5 | ✓ 一键 | — | — | — | GitHub 正式版 |

更早抽查 [0.1.0（build 1）](https://github.com/asafofer/perch/releases/tag/v0.1.0)，Bundle ID 相同。早期包没有可匹配的 Team ID，无法用新包证明签名连续性。正式目标已有开发者签名，保留团队匹配检查，未启用 `.publishedDigestOnly`。联网实测 0.1.0 返回 `unknown`，没有生成安装计划。

[发行列表](https://github.com/asafofer/perch/releases)的 35 条记录均未标为预发布。更新历史从[正式发布正文](https://api.github.com/repos/asafofer/perch/releases?per_page=40)提取，标签须匹配 `^v([0-9]+(?:\.[0-9]+)+)$`。只验收正式直装路径。商店收据与包管理器的归属判断沿用原逻辑，未对这些来源做实装承诺。

主程序为 `arm64`。新版声明最低 macOS 15.0。

## 一键安装

使用公开正式版的 [Perch-0.5.6.zip](https://github.com/asafofer/perch-releases/releases/download/v0.5.6/Perch-0.5.6.zip)（3,641,773 字节）。按包内公钥验证 Sparkle 的 Ed25519 签名，安装后另核对签名团队与公证。

### 增量更新与已停放整包

客户端使用支持增量更新的 Sparkle。本次 appcast 新版没有列出补丁。Duo 在两轮中均下载了整包。

检查了本次运行在可读的应用缓存、容器与支持目录中写入的候选归档，点击更新前未发现可复用的整包。未主动预置厂商更新包，未新增 `SelfUpdaterStash` 读取逻辑。

## Changelog

改动前，0.5.5 有 6 个结构化版本。本次从 GitHub 正式版正文解析出 35 个版本。

```text
changelog pane  recipe changelog:app.perch.mac:stable: 35 entries; newest 0.5.6: 1 items, headings []; first items ["Moving the mouse down Perch's menu bar m"]
```

## 夜扫覆盖

`duo verify` 通过 `changelog:app.perch.mac:stable`。`duo verify-install --full` 通过 `install:sparkle:app.perch.mac:stable`。

## 历史与实测

在 macOS 27.2 的 Apple Silicon VM 中，签名 Release CLI 通过 `sparkle` 原位更新。关闭时安装耗时 3.87 秒，未启动应用，复扫为最新，恢复后核对了旧版本、build、签名和原地址。运行时安装耗时 2.81 秒，旧进程保留到执行 `duo restart`。旧路径下记录的 1 个进程均退出，新进程从原路径启动并保持至少 10 秒，版本未回退。

在 macOS 27.3 上用签名版工作台复验了三种状态。关闭时点击更新后保持关闭。运行中开启自动重启时，新进程完成启动。禁用自动重启时，旧进程仍在，点击「重新启动」才切换到新版。三个场景均核对了备份。

Perch 自定义 Sparkle 界面并按 build 比较。新历史保留菜单高亮修复的正文，移除了重复摘要。

## 如何复验

从[旧版发行页](https://github.com/asafofer/perch/releases/tag/v0.5.5)取 `Perch.dmg`，与[目标版](https://github.com/asafofer/perch/releases/tag/v0.5.6)的 `Perch.dmg` 运行 `check-bundle.sh --diff`。用 `channel-verify <旧版.app> --expect stable` 核对版本源与说明，再按[验收步骤](../../verify/awesome-mac-20261230/README.md)执行更新和恢复。[分项结果](../../verify/awesome-mac-20261230/receipts.json)按 Bundle ID 与版本列出。
