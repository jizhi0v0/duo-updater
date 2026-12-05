# OmniDiskSweeper

## 覆盖

官网包 `com.omnigroup.OmniDiskSweeper` 使用 OmniSoftwareUpdate。正式包的 `OSUSoftwareUpdateTrack` 为空，公开测试包为 `test`。更新器读取 `OSUVisibleTracks` 的首项，缺省时读取包内轨道。Duo 将公开测试轨映射为 `preview`，其他非空轨道交由厂商处理。已验证的官网包无独立 Mac App Store 版本。历史归档 `1.15.1b` 的 `b` 是文件名，实包仍为同一正式轨道的 `1.15.1`/`38.0.0`。

正式 feed 与公开测试 feed 均按条目比较 `CFBundleVersion`。正式用户只收到空轨道条目，公开测试用户可收到 `test` 或构建号更高的正式版，与厂商选轨一致。正式包用 TXZ，测试包用 TBZ2，两条路径都要求同条目中对应归档的 SHA-256，并使用现有签名、Team ID、bundle ID 和所报版本校验。厂商 DMG 另有磁盘映像许可页，官方 tar 归档直接提供应用包。

## 更新日志

正式日志按版本路径读逐版正文，测试日志跟随厂商测试下载页的发布说明链接。正文的 New、Updated 和 Fixed 通过条目样式区分，标题出现在页面图例。Duo 提取该版的正文列表。

## 验证记录

2026-12-05 检查了官网 1.15.1/38.0.0、1.16/39.0.8 和测试包 1.17 test/39.0.20。实包都使用 Team `34YW5XSRB7`，新旧正式版为 universal。官方正式 feed 返回 1.16，测试 feed 返回 1.17 test。Apple Silicon 测试主机的最低系统要求分别为 macOS 11 和 14。厂商正式日志列明支持到 macOS 26，测试版日志注明改进 macOS 27 崩溃报告兼容性。

Apple Silicon macOS 27.2 VM 中，Duo 一键将运行着的 1.15.1 升级至 1.16，重开后 1.16 成功扫描测试目录。关闭应用并选择测试轨后，Duo 再从 1.16 升到 1.17 test/39.0.20，当前测试包显示已是最新。两包严格签名和 Gatekeeper 公证通过。VM 未核验完全磁盘访问授权的迁移。两个轨道的在线检查和整包校验均通过。

## 夜扫覆盖

`duo verify` 自动枚举 `vendor:com.omnigroup.OmniDiskSweeper:stable`、`vendor:com.omnigroup.OmniDiskSweeper:preview` 和对应的 `changelog:com.omnigroup.OmniDiskSweeper:stable`、`changelog:com.omnigroup.OmniDiskSweeper:preview`。`duo verify-install` 复用两个 VendorProbe ID 下载并校验完整包。公开测试页与两个公共 feed 当前没有单独的 RC 更新包，其他轨道没有收录。

[Omni Labs 下载](https://www.omnigroup.com/more) · [公测下载及日志](https://omnistaging.omnigroup.com/omnidisksweeper/) · [正式版日志](https://www.omnigroup.com/releasenotes/omnidisksweeper/1.16) · [厂商更新请求与选轨源码](https://github.com/omnigroup/OmniGroup/blob/2be207ce6f7b4f77498bb48dd5e27403fb689eb7/Frameworks/OmniSoftwareUpdate/OSUCheckOperation.m#L231)
