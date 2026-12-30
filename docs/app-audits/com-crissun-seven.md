# Seven

## 基本信息

- [Awesome Mac 条目](https://github.com/jaywcjlove/awesome-mac/blob/4e5760924b383a687951d89e1560ad8babdd4850/README.md#L1570) · [厂商仓库](https://github.com/crismakes/Seven)
- Bundle ID `com.crissun.seven`，签名团队 `5DVC822WLS`。
- 观测版本为 0.24.0（build 91） → 0.24.1（build 92）。两份官方包的 ID 和签名团队相同。

## 更新检测

旧通用 XML 停在 0.21.0 build 87。0.21.0 仍写旧地址，但更新代理在 Apple Silicon 上选择 arm64 地址。Duo 只替换与旧声明完全相同的地址。

正式直装包使用 Sparkle，按 appcast 选择适合此系统的版本。当前 [Sparkle appcast](https://raw.githubusercontent.com/crismakes/Seven/main/appcast-arm64.xml) 给出签名更新包。改动前，0.24.0 已能由 Sparkle 检测到 0.24.1。旧版 0.16.8 只能看到 0.21.0。

## 覆盖矩阵

| 直装版本 | Sparkle | MyGo | GitHub | VendorProbe | 更新说明 |
|---|---|---|---|---|---|
| 0.24.0 | ✓ 一键 | — | — | — | GitHub 正式版 |
| 0.16.8 | ✓ 一键 | — | — | — | GitHub 正式版 |

更早抽查 [0.16.8（build 73）](https://github.com/crismakes/Seven/releases/tag/v0.16.8)，Bundle ID 相同。签名团队相同，主程序架构为 `x86_64 arm64`。旧包声明的地址为 `https://raw.githubusercontent.com/crismakes/Seven/main/appcast.xml`。

[发行列表](https://github.com/crismakes/Seven/releases)的 20 条记录均未标为预发布。更新历史从[正式发布正文](https://api.github.com/repos/crismakes/Seven/releases?per_page=40)提取，标签须匹配 `^v([0-9]+(?:\.[0-9]+)+)$`。只验收正式直装路径。商店收据与包管理器的归属判断沿用原逻辑，未对这些来源做实装承诺。

主程序为 `arm64`。新版声明最低 macOS 14.0。

## 一键安装

使用公开正式版的 [Seven-0.24.1-arm64.zip](https://github.com/crismakes/Seven/releases/download/v0.24.1/Seven-0.24.1-arm64.zip)（4,013,289 字节）。按包内公钥验证 Sparkle 的 Ed25519 签名，安装后另核对签名团队与公证。

### 增量更新与已停放整包

客户端使用支持增量更新的 Sparkle。本次 appcast 新版列出 3 个补丁。Duo 两轮均从 0.24.0 应用增量到 0.24.1，每次 747,582 字节，比整包少 81.4%。

检查了本次运行在可读的应用缓存、容器与支持目录中写入的候选归档，点击更新前未发现可复用的整包。未主动预置厂商更新包，未新增 `SelfUpdaterStash` 读取逻辑。

## Changelog

改动前，0.24.0 没有更新说明。本次从 GitHub 正式版正文解析出 20 个版本。

```text
changelog pane  recipe changelog:com.crissun.seven:stable: 20 entries; newest 0.24.1: 9 items, headings ["更新内容（中文）", "What\'s New (English)", "下载 / Download"]; first items ["标准卡片模式支持拖动面板边缘双向调整面板长度与卡片大小，文字与链接卡片实时重排，", "右键点击标准卡片暂存架空白处，可选择「恢复默认尺寸」。", "冻结整屏截取保留窗口原生阴影，并修复圆角截图导出阴影时边缘出现直角切口的问题。"]
```

## 夜扫覆盖

`duo verify` 通过 `changelog:com.crissun.seven:stable`、`feed:com.crissun.seven`。`duo verify-install --full` 通过 `install:sparkle:com.crissun.seven:stable`。

## 历史与实测

在 macOS 27.2 的 Apple Silicon VM 中，签名 Release CLI 通过 `sparkle` 原位更新。关闭时安装耗时 2.6 秒，未启动应用，复扫为最新，恢复后核对了旧版本、build、签名和原地址。运行时安装耗时 5.27 秒，旧进程保留到执行 `duo restart`。旧路径下记录的 1 个进程均退出，新进程从原路径启动并保持至少 10 秒，版本未回退。

在 macOS 27.3 上用签名版工作台复验了三种状态。关闭时点击更新后保持关闭。运行中开启自动重启时，新进程完成启动。禁用自动重启时，旧进程仍在，点击「重新启动」才切换到新版。三个场景均核对了备份。

另以 0.16.8（build 73）重复两轮 CLI 和三个工作台场景，更新前由 Sparkle 提供 0.24.1，落盘后由 Sparkle 复扫。

0.16.8、0.21.0 和 0.24.0 共用签名身份。新地址原样保留，Intel 专用地址不参与映射。

## 如何复验

从[旧版发行页](https://github.com/crismakes/Seven/releases/tag/v0.24.0)取 `Seven-0.24.0-arm64.dmg`，与[目标版](https://github.com/crismakes/Seven/releases/tag/v0.24.1)的 `Seven-0.24.1-arm64.dmg` 运行 `check-bundle.sh --diff`。用 `channel-verify <旧版.app> --expect stable` 核对版本源与说明，再按[验收步骤](../../verify/awesome-mac-20261230/README.md)执行更新和恢复。[分项结果](../../verify/awesome-mac-20261230/receipts.json)按 Bundle ID 与版本列出。
