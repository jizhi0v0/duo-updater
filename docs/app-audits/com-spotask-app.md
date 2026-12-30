# SpotAsk

## 基本信息

- [Awesome Mac 条目](https://github.com/jaywcjlove/awesome-mac/blob/4e5760924b383a687951d89e1560ad8babdd4850/README.md#L1101) · [厂商仓库](https://github.com/shiquda/SpotAsk)
- Bundle ID `com.spotask.app`，签名团队 `6UR4V5Z3N7`。
- 观测版本为 0.3.3（build 29） → 0.3.4（build 30）。两份官方包的 ID 和签名团队相同。

## 更新检测

0.2.3 的 arm64 和 x86_64 包均为 build 21，均无 SUFeedURL。给缺少地址的直装包补 Apple Silicon 正式源。扫描器保留副本已有的显式地址。

正式直装包使用 Sparkle，按 appcast 选择适合此系统的版本。当前 [Sparkle appcast](https://github.com/shiquda/SpotAsk/releases/latest/download/appcast-arm64.xml) 给出签名更新包。改动前，0.3.3 已能由 Sparkle 检测到 0.3.4。0.2.3 返回 `unknown`。

## 覆盖矩阵

| 直装版本 | Sparkle | MyGo | GitHub | VendorProbe | 更新说明 |
|---|---|---|---|---|---|
| 0.3.3 | ✓ 一键 | — | — | — | GitHub 正式版 |
| 0.2.3 | ✓ 一键 | — | — | — | GitHub 正式版 |

更早抽查 [0.1.0（build 6）](https://github.com/shiquda/SpotAsk/releases/tag/v0.1.0)，Bundle ID 相同。早期包没有可匹配的 Team ID，无法用新包证明签名连续性。正式目标已有开发者签名，保留团队匹配检查，未启用 `.publishedDigestOnly`。实测 0.1.0 能发现新版，一键安装因无团队标识而跳过，文件及备份未改变。

[发行列表](https://github.com/shiquda/SpotAsk/releases)的 20 条记录均未标为预发布。更新历史从[正式发布正文](https://api.github.com/repos/shiquda/SpotAsk/releases?per_page=40)提取，标签须匹配 `^v([0-9]+(?:\.[0-9]+)+)$`。只验收正式直装路径。商店收据与包管理器的归属判断沿用原逻辑，未对这些来源做实装承诺。

主程序为 `arm64`。新版声明最低 macOS 15.0。

## 一键安装

使用公开正式版的 [SpotAsk-0.3.4-arm64.dmg](https://github.com/shiquda/SpotAsk/releases/download/v0.3.4/SpotAsk-0.3.4-arm64.dmg)（10,217,545 字节）。0.3.3 使用包内 Ed25519 公钥。0.2.3 同时缺少地址与公钥，只补地址，依赖开发者签名和团队检查，不声称使用该旧包的公钥验证。

### 增量更新与已停放整包

客户端使用支持增量更新的 Sparkle。本次 appcast 新版没有列出补丁。Duo 在两轮中均下载了整包。

检查了本次运行在可读的应用缓存、容器与支持目录中写入的候选归档，点击更新前未发现可复用的整包。未主动预置厂商更新包，未新增 `SelfUpdaterStash` 读取逻辑。

## Changelog

改动前，0.3.3 有 1 个结构化版本。本次从 GitHub 正式版正文解析出 16 个版本。

```text
changelog pane  recipe changelog:com.spotask.app:stable: 16 entries; newest 0.3.4: 22 items, headings ["Added", "Changed", "Fixed", "新增", "变更", "修复"]; first items ["Settings > Appearance > Background switc", "Left-clicking a selection prompt opens a", "Selection Assistant settings can swap wh"]
```

## 夜扫覆盖

`duo verify` 通过 `changelog:com.spotask.app:stable`、`feed:com.spotask.app`。`duo verify-install --full` 通过 `install:sparkle:com.spotask.app:stable`。

## 历史与实测

在 macOS 27.2 的 Apple Silicon VM 中，签名 Release CLI 通过 `sparkle` 原位更新。关闭时安装耗时 5.01 秒，未启动应用，复扫为最新，恢复后核对了旧版本、build、签名和原地址。运行时安装耗时 4.82 秒，旧进程保留到执行 `duo restart`。旧路径下记录的 1 个进程均退出，新进程从原路径启动并保持至少 10 秒，版本未回退。

在 macOS 27.3 上用签名版工作台复验了三种状态。关闭时点击更新后保持关闭。运行中开启自动重启时，新进程完成启动。禁用自动重启时，旧进程仍在，点击「重新启动」才切换到新版。三个场景均核对了备份。

另以 0.2.3（build 21）重复两轮 CLI 和三个工作台场景，更新前由 Sparkle 提供 0.3.4，落盘后由 Sparkle 复扫。

Intel 0.2.3 与 0.3.3 的额外实测限关闭状态。均装入原生 arm64 0.3.4 并确认启动，然后退出和恢复 Intel 原包。测试环境没有 Rosetta，未执行 Intel 旧进程交接。

厂商分别发布两种架构的 XML。另取的 Intel 0.3.3 和 0.3.4 实包实际声明 arm64 地址，不能仅凭文件名推断运行时目标。

## 如何复验

从[旧版发行页](https://github.com/shiquda/SpotAsk/releases/tag/v0.3.3)取 `SpotAsk-0.3.3-arm64.dmg`，与[目标版](https://github.com/shiquda/SpotAsk/releases/tag/v0.3.4)的 `SpotAsk-0.3.4-arm64.dmg` 运行 `check-bundle.sh --diff`。用 `channel-verify <旧版.app> --expect stable` 核对版本源与说明，再按[验收步骤](../../verify/awesome-mac-20261230/README.md)执行更新和恢复。[分项结果](../../verify/awesome-mac-20261230/receipts.json)按 Bundle ID 与版本列出。
