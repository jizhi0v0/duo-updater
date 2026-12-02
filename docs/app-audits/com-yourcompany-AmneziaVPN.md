# AmneziaVPN

## 历史与实测

2026-12-02，从 [正式版 5.1.1.10](https://github.com/amnezia-vpn/amnezia-client/releases/tag/5.1.1.10) 和 [预发布版 5.1.1.9](https://github.com/amnezia-vpn/amnezia-client/releases/tag/5.1.1.9) 的 macOS PKG 解包读取应用 Info.plist。两者均为 `com.yourcompany.AmneziaVPN`，短版本均为 5.1.1，构建号分别为 10 和 9。Homebrew 的 [amneziavpn cask](https://formulae.brew.sh/cask/amneziavpn) 也使用该正式版 PKG。日志详情依据应用的短版本和构建号定位完整 GitHub 标签；有可用更新时使用该更新的目标版本。日志配方不改变版本检测和安装。

GitHub 的版本页将安装说明放在 “Version differences”，真正的更新条目在后面的 “Changelog”。两份安装包的版本页均提供一条稳定性改进。[5.0.1.5](https://github.com/amnezia-vpn/amnezia-client/releases/tag/5.0.1.5) 还在对比链接后用段落说明安全修复。配方保留变更条目、正文段落和平台标题，跳过对比链接。只有包装说明、没有变更条目的页面走原文回退。

[4.8.8.3](https://github.com/amnezia-vpn/amnezia-client/releases/tag/4.8.8.3) 的 macOS PKG 应用标识与新版相同，但短版本和构建号是占位值 1.0 和 1.0.0。[4.8.7.2](https://github.com/amnezia-vpn/amnezia-client/releases/tag/4.8.7.2) 的 DMG 外层是 Qt 安装器，标识为 `com.yourcompany.installerbase`。安装器资源中真实应用的标识是 `e.AmneziaVPN`，同样只有 1.0 / 1.0.0。仅凭这两份应用包无法定位具体发行版，因此提供官方发行历史入口。安装器的通用标识不注册。

## 夜扫覆盖

`changelog:com.yourcompany.AmneziaVPN:-:4.8.8.3+` 随 changelog 注册表枚举。模板需要四段目标版本。无安装副本的 runner 没有该应用的版本探针或 GitHub 检测规则，`--no-installed` 扫描会显式跳过；该扫描不验证逐标签页面。变更日志不引入安装或身份监控。
