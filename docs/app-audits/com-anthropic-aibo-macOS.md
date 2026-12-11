# Claude Duet for Mac

Claude Duet 的独立 Mac 客户端由 Anthropic 以 DMG 分发，要求 Apple Silicon 和 macOS 26.5 或更高版本。2026-12-10 公开发布的 Mac 版使用 `com.anthropic.aibo.macOS`。此前的研究预览覆盖网页、iOS 和 Android。App Store 中同名条目列出的是 iPhone 和 iPad 版本。 [Mac 安装说明](https://support.claude.com/en/articles/18942477-install-and-use-claude-duet-for-mac) · [研究预览](https://claude.com/changelog/claude-duet-research-preview) · [正式发布公告](https://claude.com/changelog/claude-duet-out-of-research-preview) · [App Store](https://apps.apple.com/us/app/claude-duet-by-anthropic/id6803276000)

2026-12-11 核对时，Homebrew 的 `claude-duet` cask 尚在评审中，提案引用同一份官方更新 ZIP。 [Homebrew cask 提案](https://github.com/Homebrew/homebrew-cask/pull/310154)

## 检测与更新日志

DuoUpdater 读取包内 `SUFeedURL`。2026-12-11 检查时，公开 appcast 只有一条无渠道标签的正式版记录，短版本为 `1.261210`，构建号为 `48630813139`，最低系统版本为 `26.5`。条目只提供完整 ZIP，未列增量包、发布说明或日志链接。Anthropic 的 Duet 公告按产品功能发布，目前没有可匹配 Mac 构建号的结构化更新日志。 [Sparkle appcast](https://downloads.claude.ai/claude-duet/mac/appcast.xml) · [Duet 产品公告](https://claude.com/changelog?product=claude-duet)

在 VM 运行 `channel-verify "/Applications/Claude Duet.app" --expect stable`，实际命中 Sparkle，显示 `1.261210` 已是最新。日志面板结果为 `changelog pane  none — the pane says there are no release notes`。

## 一键安装

官网 DMG 中的应用名为 `Claude Duet.app`，更新 ZIP 中名为 `Aibo.app`。在 Apple Silicon macOS 27.2 VM 中，两份应用的 Bundle ID、短版本、构建号和代码签名 CDHash 一致，均通过严格签名校验和 Gatekeeper 公证检查，Developer ID Team 为 `Q6L2SF6YDW`。两份应用都没有 `SUPublicEDKey`，首发 ZIP 条目也没有 EdDSA 签名。通用 Sparkle 安装器按应用代码签名、Team ID 和 Bundle ID 校验更新。

同一 VM 上，`duo check` 识别名称为 Claude Duet，版本与 feed 相等。`duo install --yes` 正常退出，应用 inode 保持不变。为核验 ZIP 内的应用能装回原路径，另用本次构建的生产 `SparkleInstaller` 下载并应用官方同版本 ZIP。应用关闭时替换成功，路径仍为 `/Applications/Claude Duet.app`，inode 已改变，内容与 ZIP 内签名应用一致。

应用运行时再次执行同版本替换，原进程保持运行。`duo restart "Claude Duet"` 从原路径启动了新进程，十秒后构建号仍为 `48630813139`，严格签名与公证复验通过。

首发时没有可取得的公开旧 Mac 构建。首次真实跨版本升级和厂商自更新器已暂存新版时的行为，需待下一个公开构建验证。

## 夜扫覆盖

夜扫通过 `install:sparkle:com.anthropic.aibo.macOS:stable` 解析正式版 feed 并检查安装包身份。

使用本次构建的 `duo verify-install --full --only com.anthropic.aibo.macOS` 实跑，唯一目标返回 `ok`。检查下载了 187,562,029 字节，读到 arm64、构建号 `48630813139` 和 Team `Q6L2SF6YDW`，无警告或跳过。本次结果记录首个公开构建的签名身份。
