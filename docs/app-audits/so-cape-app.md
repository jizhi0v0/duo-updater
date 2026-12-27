# Cape

- 观测版本为 0.1.0、0.2.4、0.3.11 和 0.3.13。官网 Mac 包的 Bundle ID 和签名标识均为 `so.cape.app`，团队为 `8L5ZY5BBT6`。
- [官网](https://cape.so/)的免费版与 Pro 指向同一款 Mac 应用。[下载页](https://cape.so/download)和[发布记录](https://cape.so/changelog)只有一条公开版本线。官网将 0.3.13 标为 Beta，0.1.0 的记录也称其为首个测试版。历次实包名称为 Cape.app，包内均为普通三段版本号，未发现平行维护的另一条发布渠道、旧 ID 或不同签名团队。
- 通用检测未发现 Sparkle、electron-builder 或 MyGo 源。官网直装包没有独立的渠道标识，使用 Duo 的默认渠道 stable。VendorProbe 跟踪这条公开版本线，有其他明确渠道标识的副本不匹配这组规则。

## 覆盖清单

| 官网副本 | 版本和系统 | 选包 |
|---|---|---|
| 通用版 | 0.1.0 最低为 macOS 13.0，0.2.4、0.3.11、0.3.13 均为 26.0 | 取清单顶层的完整 ZIP |
| Apple Silicon 版 | 0.3.13，最低为 macOS 26.0 | 取 `variants.arm64` |
| Intel 版 | 0.3.13，最低为 macOS 26.0 | 取 `variants.x86_64`，Apple Silicon 主机需能运行 Intel 应用才提供一键安装 |

0.1.24 的更新日志宣布最低系统提高到 macOS 26。Duo 读取本次清单的 `minimum_system`，在较旧系统上提示版本要求。旧版通用包可以在满足新要求的系统上升级。0.3.13 新增分架构下载，并明示更新保留原来的包型。Duo 读取 `Contents/MacOS/cape` 的 Mach-O 架构，在无法确认时仅显示检测结果和官网下载页。

## 更新检测和安装

[Mac 更新清单](https://cdn.cape.so/mac/latest.json)给出人人可下载的公开发行版，无需设备参数。Duo 以根对象的 `version` 与 `CFBundleShortVersionString` 比较，以 `date` 记录发布时间。实测各版本的 `CFBundleVersion` 与显示版本相同。

每个包的 `url` 必须与官网 CDN、版本和架构组成的完整地址相同，`sha256` 取自同一对象。缺少有效摘要、系统要求或相应架构的包时不借用其他包。安装时验证 ZIP 的 SHA-256、签名、身份、可运行性和签名包内的显示版本，并复核下载包、报价与当前副本的架构是否一致。包根为 `Cape.app`。

| 机制 | 客户端证据 | 服务端或实测 | Duo |
|---|---|---|---|
| 增量更新 | 0.3.13 的可执行文件未见 bspatch 标记，客户端能力未确认 | 2026-12-27 获取的公开清单只列完整 ZIP | 下载完整 ZIP |
| 已停放整包 | 0.3.11 将新版解压到 `~/Library/Caches/Cape/updates/.tmp*/unpacked/Cape.app` | 出现 Update ready 时，包内已是 0.3.13，文件合计 117,295,159 字节，严格验签通过。退出后缓存目录中的应用原位移到安装位置，inode 相同 | Duo 下载官网 ZIP，未复用该目录 |

## Changelog

[更新日志](https://cape.so/changelog)按日期和版本组织。Duo 提取各分组的标题和完整列表，略过页首重复的精选内容。没有分组标题的早期版本保留正文。

```text
    changelog pane  recipe changelog:so.cape.app:stable: 12 entries; newest 0.3.13: 35 items, headings ["Fonts", "Layers", "Projects", "Agents", "Inspector and Quick Actions", "Keyboard navigation", "Mac downloads", "Other changes", "Fixes"]; first items ["Search the fonts in your project, on you", "Choose Manage fonts → Add fonts to impor", "Preview changes to a variable font’s wei"]
```

## 夜扫覆盖

三个版本探针分别为 `vendor:so.cape.app:stable:universal`、`vendor:so.cape.app:stable:arm64`、`vendor:so.cape.app:stable:x86_64`。完整安装包检查各在上述 ID 前加 `install:`。新旧通用版共用第一个探针。日志检查为 `changelog:so.cape.app:stable`。`duo verify` 通过三个版本探针和日志检查，`duo verify-install --full` 通过三种 ZIP 的完整校验。

## 历史与实测

2026-12-27，`check-bundle.sh` 核对了上述四个版本共六份官网 ZIP。严格验签均通过，Gatekeeper 均报告 `Notarized Developer ID`。0.3.11 到 0.3.13 的通用包保持相同身份、团队和架构。0.3.13 的三个下载文件与清单的字节数和 SHA-256 全部相符。

| ZIP | 字节数 | SHA-256 |
|---|---:|---|
| [通用](https://cdn.cape.so/mac/Cape-0.3.13.zip) | 52,760,922 | `4f7ea0a6fb1bc0500dce4bd29a3802e7209973356da45a61d90cf75dad2866be` |
| [Apple Silicon](https://cdn.cape.so/mac/Cape-0.3.13-arm64.zip) | 26,094,039 | `f693d7ed1a864bbb798e803006b2e05b267e3c5a1a7861ca16a44866ff44ac7e` |
| [Intel](https://cdn.cape.so/mac/Cape-0.3.13-x86_64.zip) | 28,221,846 | `26cc25a748d4b3afe1bfa0164134963cfc4610d1758cc7a4792fe60c83380302` |

官网日志有 12 个版本，0.3.13 的完整列表有 9 个分组共 35 条。`channel-verify` 在 0.1.0 和 0.3.11 通用版上得到 0.3.13，0.3.13 的三种包均为最新。

在 macOS 27.2 虚拟机用已签名的 Release 版从工作台测试 0.3.11 通用包。关闭状态更新到 0.3.13 后保持关闭。关闭 Cape 的 Download updates automatically 并确认没有缓存包，运行中更新时，Duo 自动重启开启会换到新进程，关闭则保留原进程，点击 Relaunch 后换到新进程。三次更新均保留 0.3.11 备份，签名与 Gatekeeper 检查通过，复查为最新。若 Cape 已停放同版更新，退出时还会应用它自己的副本。退出与运行中升级、重启和备份按提交记录在关联 [#2741](https://github.com/jizhi0v0/duo-updater/issues/2741) 的 PR 中。

## 如何复验

1. 从上述清单下载三份 ZIP，以 `shasum -a 256` 比对各自摘要。另取 [0.3.11 通用包](https://cdn.cape.so/mac/Cape-0.3.11.zip)，运行 `bash .agents/skills/coverage-discovery/scripts/check-bundle.sh --diff Cape-0.3.11.zip Cape-0.3.13.zip`。对单架构包分别运行同一脚本，不加 `--diff`。
2. 将每份包用 `ditto -x -k` 解到单独目录。对每个 `Cape.app` 运行 `swift run --package-path application-test channel-verify <app> --expect stable`。
3. 在隔离环境分别用已退出和运行中的旧版执行 `duo check so.cape.app --all --json`、`duo install so.cape.app --yes --json`，检查备份、版本和签名。运行中的旧版还要在重启后检查新进程及功能，再次检测应为最新。
4. 运行 `duo verify --only so.cape.app` 与 `duo verify-install --full --only so.cape.app`，逐项核对探针、日志及三份整包。
