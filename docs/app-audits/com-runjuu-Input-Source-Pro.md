# Input Source Pro

> 2026-12-12 · S+B · 官网直装与 Homebrew

## 分发与副本

[官网](https://inputsource.pro/) 和 [GitHub Releases](https://github.com/runjuu/InputSourcePro/releases) 提供同一产品的正式版与 Beta，Homebrew `input-source-pro` cask 下载正式版 DMG。两轨均为 `com.runjuu.Input-Source-Pro`，Team `468WY4C4MA`。包内 `SUFeedURL` 均为正式版地址。正式版 2.13.2 (1171)、2.14.0 (1182) 及 Beta 1243、1244 使用相同 Ed25519 公钥。

## 更新检测与日志

- 厂商[引入双轨](https://github.com/runjuu/InputSourcePro/commit/f38be96ff)后，[更新器](https://github.com/runjuu/InputSourcePro/blob/2.14.0/Input%20Source%20Pro/Models/PreferencesVM.swift)优先读取 `receivesBetaUpdates`。未选择时以包内 [ISPReleaseChannel](https://github.com/runjuu/InputSourcePro/blob/2.14.0/Input%20Source%20Pro/Utilities/AppKit/Bundle%2BVersion.swift) 为准。无该标记的 2.12.0 仍跟随正式版。Homebrew 托管副本可跟随 Beta 偏好，用户显式选择仅 Homebrew 时保持该限制。
- [正式版](https://inputsource.pro/stable/appcast.xml)和 [Beta](https://inputsource.pro/beta/appcast.xml) 各有一份无标签 appcast，均发布完整 DMG，最低系统 12.0，未见差分包。Beta 1243、1244 的包内短版本均为 2.12.0，与旧正式版重叠。Beta appcast 的短版本则为字面量 Beta，比较依据是 build。
- 正式版 appcast 内联 HTML，2.14.0 在原生面板显示 9 项，保留 What's new、Improvements 和 New contributors。Beta 只给出跟踪 GitHub 开发进度的链接，没有分版本改动说明。

## 夜扫覆盖

`duo verify-install --only com.runjuu.Input-Source-Pro --full` 枚举 `sparkle:com.runjuu.Input-Source-Pro:stable` 和 `sparkle:com.runjuu.Input-Source-Pro:beta` 两个目标，分别校验对应 appcast、完整包及 Ed25519 签名。

## 历史与实测

原生产链在 Beta 1243 上选中正式版 2.14.0 (1182)，显示已是最新版，遗漏 Beta 1244。

## 一键安装与复验

- 2026-12-12 在 Apple Silicon macOS 27.2 VM 用 `channel-verify` 验证官网包。正式版 2.12.0 (707) 和 2.13.2 (1171) 检出 2.14.0 (1182)，1182 显示已是最新版。Beta 1243 检出 1244，1244 显示已是最新版，日志面板仅显示 91 字符的内联说明。偏好开启时 1171 选 Beta、707 仍走正式版，关闭时 1244 跟随正式版且不降级。
- 同日使用 Developer ID 签名 CLI 在 VM 对关闭的 App 执行 `duo install com.runjuu.Input-Source-Pro --yes`，1171 → 1182 和 1243 → 1244 均完成原位升级。两次均经过下载签名和代码签名验证，复检已是最新，Team、严格签名及 Gatekeeper 公证检查通过。双轨完整安装包夜扫命中两项，均通过。
- 测试使用偏好键直接切换渠道，没有操作 App 界面。未测试运行中换包、重启、登录项或输入法辅助组件的运行状态。
