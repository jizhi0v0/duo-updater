# QLMarkdown

> 2026-12-10 · S · 官方 GitHub Releases

## 官网正式版

- [旧版 1.5.6](https://github.com/sbarex/QLMarkdown/releases/download/1.5.6/QLMarkdown.zip)和[当前版 1.5.7](https://github.com/sbarex/QLMarkdown/releases/download/1.5.7/QLMarkdown.zip)均为通用 ZIP，应用 ID 为 `org.sbarex.QLMarkdown`，Developer ID Team 为 `D5VMCLD3ZK`。两个实包均通过严格代码签名和 Gatekeeper 公证检查。官网包内含 Quick Look 扩展。
- 两个版本使用同一个 [Sparkle appcast](https://sbarex.github.io/QLMarkdown/appcast.xml)和同一 EdDSA 公钥。生产来源链使用包内清单和对应的 EdDSA 签名 ZIP。

## 历史与实测

在 Apple Silicon macOS 27.3 上，`channel-verify` 从 1.5.6（58）检出 1.5.7（59），当前版显示已是最新。原生面板显示 1.5.7 的 6 条结构化内容，简短段落标签按正文呈现。

官网 1.0.24 和 1.5.0 样本使用相同的 appcast、公钥和应用 ID，均检测到 1.5.7。1.0.24 样本是 ad-hoc 签名。Duo 对这类安装要求更新前后保持签名类型，签名切换时需手动安装厂商正式包。

[1.0b2 预览包](https://github.com/sbarex/QLMarkdown/releases/tag/1.0b2)内的版本为 1.0，包标识拼作 `org.sbarex.QLMardown`，没有 Sparkle feed。Duo 读取同一项目的 GitHub 正式发行版。由于签名类型和应用 ID 均有变化，这组副本从厂商发布页手动升级。

## 夜扫覆盖

`sparkle:org.sbarex.QLMarkdown:stable` 登记官网正式版 feed 和实包内的 EdDSA 公钥。

`github:sbarex/QLMarkdown:stable` 检查早期预览包的正式版本来源。旧预览包的规则无自动安装资产。
