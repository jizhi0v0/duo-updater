# CurlGo

## 基本信息

- [Awesome Mac 条目](https://github.com/jaywcjlove/awesome-mac/blob/4e5760924b383a687951d89e1560ad8babdd4850/README.md#L603) · [厂商仓库](https://github.com/echoVic/curlgo)
- Bundle ID `com.echovic.curlgo`，签名团队 `8LH7PFQJ89`。
- 观测版本为 0.2.1（build 0.2.1） → 0.2.2（build 0.2.2）。两份官方包的 ID 和签名团队相同。

## 更新检测

0.1.0 没有更新器，厂商要求手动升级一次。用版本化 arm64 DMG 补齐旧包。0.1.1 起优先读取 MyGo，cli-v 开头的标签属于另一个产品入口。

正式直装包从可执行文件提取 MyGo 地址和公钥，使用 Apple Silicon 清单。[MyGo 清单](https://github.com/echoVic/curlgo/releases/latest/download/update-darwin-arm64.json) 提供完整归档及其签名。早期无更新器的版本走 GitHub，安装文件匹配 `^curlgo-[0-9]+(?:\.[0-9]+)+-arm64\.dmg$`，更新后优先使用 MyGo。同一 Bundle ID 的新版在 MyGo 检测失败时也可能继续查询 GitHub。改动前，0.2.1 已能由 MyGo 检测到 0.2.2。0.1.0 则返回 `unknown`。

## 覆盖矩阵

| 直装版本 | Sparkle | MyGo | GitHub | VendorProbe | 更新说明 |
|---|---|---|---|---|---|
| 0.2.1 | — | ✓ 一键 | 检测备用 | — | GitHub 正式版 |
| 0.1.0 | — | — | ✓ 一键 | — | GitHub 正式版 |

更早抽查 [0.1.0（build 0.1.0）](https://github.com/echoVic/curlgo/releases/tag/v0.1.0)，Bundle ID 相同。签名团队相同，主程序架构为 `arm64`。

[发行列表](https://github.com/echoVic/curlgo/releases)的 7 条记录均未标为预发布。更新历史从[正式发布正文](https://api.github.com/repos/echoVic/curlgo/releases?per_page=40)提取，标签须匹配 `^v([0-9]+(?:\.[0-9]+)+)$`。只验收正式直装路径。商店收据与包管理器的归属判断沿用原逻辑，未对这些来源做实装承诺。

主程序为 `arm64`。新版声明最低 macOS 12.0。

## 一键安装

使用公开正式版的 [curlgo-0.2.2-darwin-arm64.tar.gz](https://github.com/echoVic/curlgo/releases/download/v0.2.2/curlgo-0.2.2-darwin-arm64.tar.gz)（7,277,133 字节）。MyGo 使用嵌入的 Ed25519 公钥核验归档的 SHA-256 签名，另核对应用的签名团队和公证。早期 GitHub 路径另取 [curlgo-0.2.2-arm64.dmg](https://github.com/echoVic/curlgo/releases/download/v0.2.2/curlgo-0.2.2-arm64.dmg)（5,443,065 字节），使用发布摘要和团队检查。

### 增量更新与已停放整包

客户端使用支持增量更新的 MyGo。当前 arm64 清单列出 3 个补丁。Duo 两轮均从 0.2.1 应用增量到 0.2.2，每次 1,450,399 字节，比整包少 80.1%。

检查了本次运行在可读的应用缓存、容器与支持目录中写入的候选归档，点击更新前未发现可复用的整包。未主动预置厂商更新包，未新增 `SelfUpdaterStash` 读取逻辑。

## Changelog

改动前，0.2.1 有 1 个结构化版本。本次从 GitHub 正式版正文解析出 5 个版本。

```text
changelog pane  recipe changelog:com.echovic.curlgo:stable: 5 entries; newest 0.2.2: 4 items, headings []; first items ["**Session-ending saves** — logging out, ", "**MyGo 0.9.0** — the app now builds on M", "**macOS Apple Silicon** — `curlgo-0.2.2-"]
```

## 夜扫覆盖

`duo verify` 通过 `changelog:com.echovic.curlgo:stable`、`github:echoVic/curlgo:stable`、`mygo:com.echovic.curlgo`。`duo verify-install --full` 通过 `install:github:echoVic/curlgo:stable`。MyGo 走清单和签名校验，本次用真实安装核对下载及还原，未将其计为独立整包夜扫。

## 历史与实测

在 macOS 27.2 的 Apple Silicon VM 中，签名 Release CLI 通过 `vendor` 原位更新。关闭时安装耗时 4.55 秒，未启动应用，复扫为最新，恢复后核对了旧版本、build、签名和原地址。运行时安装耗时 3.8 秒，旧进程保留到执行 `duo restart`。旧路径下记录的 1 个进程均退出，新进程从原路径启动并保持至少 10 秒，版本未回退。

在 macOS 27.3 上用签名版工作台复验了三种状态。关闭时点击更新后保持关闭。运行中开启自动重启时，新进程完成启动。禁用自动重启时，旧进程仍在，点击「重新启动」才切换到新版。三个场景均核对了备份。

另以 0.1.0（build 0.1.0）重复两轮 CLI 和三个工作台场景，更新前由 GitHub 提供 0.2.2，落盘后由 MyGo 复扫。

退出时若保存失败，应用可取消退出。实测只覆盖无未保存请求的空闲窗口。

## 如何复验

从[旧版发行页](https://github.com/echoVic/curlgo/releases/tag/v0.2.1)取 `curlgo-0.2.1-arm64.dmg`，与[目标版](https://github.com/echoVic/curlgo/releases/tag/v0.2.2)的 `curlgo-0.2.2-arm64.dmg` 运行 `check-bundle.sh --diff`。用 `channel-verify <旧版.app> --expect stable` 核对版本源与说明，再按[验收步骤](../../verify/awesome-mac-20261230/README.md)执行更新和恢复。[分项结果](../../verify/awesome-mac-20261230/receipts.json)按 Bundle ID 与版本列出。
