# 有道云笔记

审计日期 2026-12-12。[官网](https://note.youdao.com/) Mac 正式版，Bundle ID `ynote-desktop`，Developer ID Team `VHJLLQ36QB`。

## 覆盖与检测

[Apple Silicon 正式版清单](https://artifact.lx.netease.com/download/ynote-electron/latest-arm64-mac.yml) 的 8.2.100 匹配应用短版本，构建号为 8.2.100.14185。签名包内 `app-update.yml` 指定 generic provider 和 `channel: latest-arm64`，由 ElectronManifestSource 检测。

- [Homebrew youdaonote](https://formulae.brew.sh/cask/youdaonote) 按架构选择 DMG。Apple Silicon 应用最低系统版本为 10.13。未见按系统版本拆分的资产。
- 同目录 `latest-mac.yml` 与 `beta-mac.yml` 均指向不带架构后缀的同一 8.2.100 ZIP，与 arm64 正式包的摘要不同。未找到声明使用 beta 清单的独立 Mac 发行包。不根据文件名推测渠道，不改写应用声明的更新源。
- cask 的清理清单还列出旧容器 `com.youdao.note.YoudaoNoteMac`，不足以证明同一安装路径。未建立跨身份迁移。商店副本不走官网替换。

## Changelog

从正式版清单的 releaseNotes 读取当前版本的分组、项目与发布日期。去掉行尾的分隔符和末尾致谢，保留「功能升级」标题。没有将其他平台或测试清单混入正式版。

## 一键安装

沿用 Electron 的完整 ZIP、SHA-512 和签名校验，无差分资产。自更新缓存目录名为 `ynote-desktop-updater`，未实测缓存复用。本次不改变安装路径，未做旧版原位升级。

## 夜扫覆盖

`AuditedUpdateFeeds` 登记 `electron:ynote-desktop:stable`，安装包检查对应 `install:electron:ynote-desktop:stable`。日志检查 `changelog:ynote-desktop:stable` 返回 8.2.100 一条记录，无告警。复验使用 `duo verify-install --full --only ynote-desktop` 和 `duo verify --changelog --only ynote-desktop`。

2026-12-12 在 Apple Silicon VM 运行上述安装包检查，完整读取 278,459,746 字节的 ZIP，身份与签名检查通过。此次为夜扫首次观测。

## 历史与实测

Apple Silicon macOS 27.2 VM 只读挂载 8.2.92 和 8.2.100 DMG。两版签名严格验证和公证检查均通过，Team 相同。`channel-verify <应用> --expect stable` 均命中 Electron，选择 arm64 ZIP，8.2.92 提示升级，8.2.100 显示已是最新版。两个版本都展示 8.2.100 的三条改进和「功能升级」标题。改动前 8.2.100 无日志。
