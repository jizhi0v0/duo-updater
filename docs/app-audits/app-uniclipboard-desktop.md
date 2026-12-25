# Unic Desktop

`app.uniclipboard.desktop` 独立版按默认配置文件 unic/config.toml 的 [desktop] 表读取 update_channel。缺省使用 [Stable](https://release.uniclipboard.app/v1/desktop/stable.json)，显式 alpha 使用 [Alpha](https://release.uniclipboard.app/v1/desktop/alpha.json)。自定义 profile 和环境变量指定的路径不在覆盖范围。无法识别的渠道、便携数据目录不参与更新。移动端、CLI 和桌面共享仓库，不能使用仓库 Latest。

按[桌面更新器](https://github.com/UniClipboard/UniClipboard/blob/desktop/v2.7.0-build.7/internal/desktopupdate/source.go)选择唯一的 darwin-arm64 updater 完整 app.tar.gz，以[发布公钥](https://github.com/UniClipboard/UniClipboard/blob/desktop/v2.7.0-build.7/release/products.toml)核验 SHA-256 原始字节的 Ed25519 签名。安装检查大小、摘要、应用签名和团队、版本、构建号及包内 release-identity.json。先比较三段版本，版本相同再比较构建号。

## 历史与实测

2026-12-25，Apple Silicon macOS 27.2 VM。官方 2.7.0 build 7 和 9 的团队均为 8XG39X5CL8。默认配置检出 build 9，实际下载 60,172,797 字节并替换，严格验签通过，复扫已是最新。显式 Alpha 检出 2.8.0 build 2。渠道取决于偏好，不能从 build 7 曾作为预发布版这一点推断。
