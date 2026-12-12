# CodeRunner

> 2026-12-12 · S · [官网](https://coderunnerapp.com/)正式版

## 分发与更新

[旧版 4.5](<https://coderunnerapp.com/download/update/CodeRunner-4.5.zip>) 与 [新版 4.6](<https://coderunnerapp.com/download/update/CodeRunner-4.6.zip>) 的 Bundle ID 均为 `com.krill.CodeRunner`，Team 均为 `R4GD98AJF9`。新版为 Universal，要求 macOS 12 或更高版本。[正式版 appcast](https://coderunnerapp.com/appcast.xml) 中未见独立测试频道标签。[厂商](https://coderunnerapp.com/)也提供 Mac App Store 版。商店用户如希望改用官网版，需在保留商店副本的情况下先生成授权码，不能直接覆盖。

## 实测

Sparkle 已提供结构化日志，4.6 解析到七个条目。当前条目还提供三个差分包。

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名与 Gatekeeper 公证检查。

[2.3（7057）](https://coderunnerapp.com/download/update/CodeRunner-2.3.zip) 和 [3.1（21730）](https://coderunnerapp.com/download/update/CodeRunner-3.1.zip) 的 Bundle ID、Team 及更新源与当前版一致，但没有 SUPublicEDKey。两者同样可检测到 4.6。旧版跨大版本只验证了检测，未实测旧授权能否继续使用。

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install com.krill.CodeRunner --route sparkle --yes` 成功原位升级 4.5 (67850) → 4.6 (68412)。更新时核验了 Sparkle 归档签名。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 18 个版本，最新版有 7 条结构化说明。

## 夜扫覆盖

`sparkle:com.krill.CodeRunner:stable` 登记正式版 feed 与新版公钥。

`duo verify-install --full --only com.krill.CodeRunner` 首次核验通过，新版完整归档签名与登记公钥匹配。

`sparkle:com.krill.CodeRunner:stable:legacy-no-key` 单独核对旧版无公钥路径，不继承 4.6 的公钥。完整归档的 Bundle ID 和 Team 检查通过。
