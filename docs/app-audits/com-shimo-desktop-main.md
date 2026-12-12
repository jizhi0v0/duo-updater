# 石墨文档

审计日期 2026-12-12。官网桌面正式版，Bundle ID `com.shimo.desktop.main`，Developer ID Team `Z35T9799TW`。

## 覆盖与检测

[Apple Silicon 清单](https://as.smvm.cn/panther/shimo/release/darwin/arm64/shimo-mac.yml) 给出版本 3.1.1，匹配签名包的短版本。构建号 `3.1.1-release.6d78b4a.shimo` 还带提交标识。应用内 `app-update.yml` 指定 generic provider 和 `channel: shimo`，由 ElectronManifestSource 检测。这里的 shimo 是清单文件名的一部分。没有发现公开测试渠道，同目录的 beta、alpha 和 latest 清单均返回 403。

- [Homebrew shimonote](https://formulae.brew.sh/cask/shimonote) 按架构区分下载。Duo 的夜扫取 arm64 正式包。另一个 [Intel 清单](https://as.smvm.cn/panther/shimo/release/darwin/x64/shimo-mac.yml) 只有 x64 包，通用 Electron 源在 Apple Silicon 上拒绝这些安装资产，不跨架构绑定。未验证 Rosetta 副本。
- arm64 应用的最低系统版本为 10.11.0。未见按 macOS 版本拆分的资产。未发现需要迁移的其他 Bundle ID 或 Team。商店副本不在此更新路径内。

## 一键安装

清单列出完整 ZIP 和 DMG，无差分链接。Duo 选择 ZIP，沿用 Electron 的 SHA-512 校验和签名身份检查。自更新缓存目录名为 `shimo-updater`，未实测缓存复用。此轮未改变安装路径。清单只公布当前版本，未取得可验证的上一版做原位升级。

## Changelog

清单没有版本说明，未找到可按 Mac 客户端版本匹配的公开历史。日志面板显示无更新说明。

## 夜扫覆盖

`AuditedUpdateFeeds` 登记 `electron:com.shimo.desktop.main:stable`，安装包检查对应 `install:electron:com.shimo.desktop.main:stable`。复验命令为 `duo verify-install --full --only com.shimo.desktop.main`。

2026-12-12 在 Apple Silicon VM 运行上述安装包检查，完整读取 365,128,436 字节的 ZIP，身份与签名检查通过。此次为夜扫首次观测。

## 历史与实测

Apple Silicon macOS 27.2 VM 解压 365,128,436 字节的 3.1.1 ZIP。摘要匹配清单，签名严格验证和公证检查通过。`channel-verify <应用> --expect stable` 命中 Electron，选择 arm64 ZIP，显示已是最新版。首次观测不代表已验证跨版本签名连续性。
