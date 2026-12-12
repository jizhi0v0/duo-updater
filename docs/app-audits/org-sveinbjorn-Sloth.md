# Sloth

> 2026-12-12 · S · [官网](https://sveinbjorn.org/sloth)正式版

## 分发与更新

[旧版 3.5](<https://sveinbjorn.org/files/software/sloth/sloth-3.5.zip>) 与 [新版 3.6](<https://sveinbjorn.org/files/software/sloth/sloth-3.6.zip>) 的 Bundle ID 均为 `org.sveinbjorn.Sloth`，Team 均为 `5WX26Y89JP`。新版为 Universal，要求 macOS 11.5 或更高版本。[正式版 appcast](https://sveinbjorn.org/files/appcasts/SlothAppcast.xml) 中未见独立测试频道标签。[3.2（300）](https://sveinbjorn.org/files/software/sloth/sloth-3.2.zip) 已使用同一个 feed、公钥和 Team，实测也能识别 3.6。

## 历史与实测

从 appcast 内联 HTML 中提取版本、发布日期和条目，保留原来混入条目的二级标题。

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名与 Gatekeeper 公证检查。

[1.7 ZIP](https://sveinbjorn.org/files/software/sloth/sloth-1.7.zip) 是未签名 x86_64 包，声明 HTTP 地址。仅将这个地址改为同域同路径的 HTTPS。该包没有可验证的签名 Team，应手动安装官网签名版。[2.9 ZIP](https://sveinbjorn.org/files/software/sloth/sloth-2.9.zip) 已有当前 Team 和 HTTPS 地址，仍没有 SUPublicEDKey。两版均能检测到 3.6。

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install org.sveinbjorn.Sloth --route sparkle --yes` 成功原位升级 3.5 (368) → 3.6 (392)。更新时核验了 Sparkle 归档签名。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 1 个版本，最新版有 5 条结构化说明。

## 夜扫覆盖

`sparkle:org.sveinbjorn.Sloth:stable` 登记正式版 feed 与新版公钥。

`duo verify-install --full --only org.sveinbjorn.Sloth` 首次核验通过，新版完整归档签名与登记公钥匹配。

`duo verify --changelog --only org.sveinbjorn.Sloth` 通过，`changelog:org.sveinbjorn.Sloth:-` 解析到 1 个版本。

`duo verify --only org.sveinbjorn.Sloth` 的 `feed:org.sveinbjorn.sloth` 已检查 HTTPS 目标及归档可达性。`sparkle:org.sveinbjorn.Sloth:stable:legacy-no-key` 通过完整安装包身份检查。2.9 升至 3.6 需要单独确认跨大版本更新，`--yes` 按预期跳过，未替换旧包。
