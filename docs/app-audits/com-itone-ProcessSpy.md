# ProcessSpy

> 2026-12-12 · S · [官网](https://process-spy.app/)正式版

## 分发与更新

[旧版 1.15.1](<https://process-spy.app/archive/ProcessSpy_1.15.1.zip>) 与 [新版 1.15.2](<https://process-spy.app/archive/ProcessSpy_1.15.2.zip>) 的 Bundle ID 均为 `com.itone.ProcessSpy`，Team 均为 `CU2ZY4UU43`。新版为 Universal，要求 macOS 14.0 或更高版本。[正式版 appcast](https://process-spy.app/archive/appcast.xml) 中未见独立测试频道标签。

## 历史与实测

厂商在 appcast 仅提供 fullReleaseNotesLink，通用更新源的面板未显示日志。改读[完整更新历史](https://process-spy.app/changelog)，按每个 article 中的版本标题和列表分段。1.15.2 的 feed 还提供差分更新。

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名与 Gatekeeper 公证检查。

[1.2.1 ZIP](https://process-spy.app/archive/ProcessSpy_1.2.1.zip) 的显示版本为 1.2，构建号为 1.2.1。原 Netlify 地址返回 HTTP 404，只将该地址替换为当前 feed。[1.4.0 ZIP](https://process-spy.app/archive/ProcessSpy_1.4.0.zip) 声明的 Vercel 地址仍会重定向至当前 feed，实测可以检测 1.15.2，所以保留厂商地址。两版与当前版的公钥、Team 和 Bundle ID 均一致。

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install com.itone.ProcessSpy --route sparkle --yes` 成功原位升级 1.15.1 (1.15.1) → 1.15.2 (1.15.2)。更新时核验了 Sparkle 归档签名。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 40 个版本，最新版有 2 条结构化说明。

## 夜扫覆盖

`sparkle:com.itone.ProcessSpy:stable` 登记正式版 feed 与新版公钥。

`duo verify-install --full --only com.itone.ProcessSpy` 首次核验通过，新版完整归档签名与登记公钥匹配。

`duo verify --changelog --only com.itone.ProcessSpy` 通过，`changelog:com.itone.ProcessSpy:-` 解析到 40 个版本。

`duo verify --only com.itone.ProcessSpy` 的 `feed:com.itone.processspy` 已核验 Netlify 替换规则。`sparkle:com.itone.ProcessSpy:stable:vercel` 单独检查仍有效的重定向，完整 ZIP 公钥签名、应用标识及 Team 均通过。1.2.1 在替换前报 HTTP 404，替换后通过归档签名和代码签名校验并原位升级到 1.15.2，复检为最新。
