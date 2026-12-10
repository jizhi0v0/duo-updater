# Syntax Highlight

> 2026-12-10 · S · 官方 GitHub Releases

## 官网正式版

- [旧版 2.1.31](https://github.com/sbarex/SourceCodeSyntaxHighlight/releases/download/2.1.31/Syntax.Highlight.zip)和[当前版 2.1.32](https://github.com/sbarex/SourceCodeSyntaxHighlight/releases/download/2.1.32/Syntax.Highlight.zip)均为通用 ZIP，应用 ID 为 `org.sbarex.SourceCodeSyntaxHighlight`，Developer ID Team 为 `D5VMCLD3ZK`。两个实包均通过严格代码签名和 Gatekeeper 公证检查。官网包内含 Quick Look 扩展和 XPC 服务。
- 两个版本使用同一个 [Sparkle appcast](https://sbarex.github.io/SourceCodeSyntaxHighlight/appcast.xml)和同一 EdDSA 公钥。生产来源链使用包内清单和对应的 EdDSA 签名 ZIP。

## 历史与实测

在 Apple Silicon macOS 27.3 上，`channel-verify` 从 2.1.31（80）检出 2.1.32（81），当前版显示已是最新。原生面板显示 2.1.32 的 17 条结构化内容，简短段落标签按正文呈现。需要网页回退时，Duo 提供 [厂商发布记录](https://github.com/sbarex/SourceCodeSyntaxHighlight/releases)。

官网 2.1.0 样本使用同一 appcast、公钥和应用 ID，仍可检测 2.1.32。它是 ad-hoc 签名。Duo 对这类安装要求更新前后保持签名类型，签名切换时需手动安装厂商正式包。

[1.0b6 预览包](https://github.com/sbarex/SourceCodeSyntaxHighlight/releases/tag/1.0b6)内的版本为 1.0，为支持 Rosetta 的 64 位 Intel 包。该包的应用 ID 与现版一致，没有内置 Sparkle feed。Duo 为这类副本补用厂商正式版 feed。旧包采用 ad-hoc 签名且没有 EdDSA 公钥，升级到 Developer ID 版需手动换包。

## 夜扫覆盖

`sparkle:org.sbarex.SourceCodeSyntaxHighlight:stable` 登记官网正式版 feed 和实包内的 EdDSA 公钥。

`feed:org.sbarex.sourcecodesyntaxhighlight` 检查补齐的公开 feed。补齐的 feed 与新包声明的 feed 相同。

`sparkle:org.sbarex.SourceCodeSyntaxHighlight:stable:legacy-no-key` 从补齐的 feed 验收当前 ZIP 的发行身份。早期副本缺少签名信任锚，仍走手动升级。
