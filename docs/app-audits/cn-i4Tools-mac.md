# 爱思助手（Mac）

## 覆盖

官网 Mac 版使用 `cn.i4Tools.mac`。官网分开提供 Apple 芯片和 Intel 安装包。公开下载页面只展示前两段版本，Apple 芯片按钮的 `302 Location` 给出含完整版本的 DMG 文件名。Duo 用该文件名中的三段版本比较官网副本的 `CFBundleShortVersionString`。

- **检测**。复用现有重定向探针，读取官方 Apple 芯片短链的响应头。短链跨版本指向新的 DMG。检测可提示更新并打开官网产品页。
- **一键安装**。本轮样本的 DMG 内 PKG 未签名，载荷无 Apple Team ID，Gatekeeper 拒绝安装及执行。保留官网页入口。
- **结构化日志**。未核实可对应该 Mac 构建的公开逐版日志。

[官网产品页](https://www.i4.cn/install) · [Apple 芯片短链](https://url.i4.cn/FFRBr2aa)

## 历史与实测

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 只读挂载官网下载的 `i4Tools_v9.12.019_arm64.dmg` 并展开其中的 `i4tools_arm64.pkg`。载荷 `i4Tools.app` 的营销版本和构建号均为 `9.12.019`，未声明 `SUFeedURL`。同一 VM 只读展开了官网 9.02.009 旧包，其 Bundle ID 相同，营销版本和构建号均为 `9.02.009`。签名 `channel-verify` 通过生产更新链对旧包提示更新至 `9.12.019`，当前包判为已是最新版。两个结果的下载入口都是官网产品页。

[2025-11-26](https://web.archive.org/web/20251126072900id_/https://url.i4.cn/FFRBr2aa) 和 [2026-02-03](https://web.archive.org/web/20260203144503id_/https://url.i4.cn/FFRBr2aa) 的同一短链分别跳转到 `9.0.058` 和 `9.02.009`。[2026 年 11 月初的官网存档](https://web.archive.org/web/20261101000000id_/https://www.i4.cn/) 中，Apple 芯片版显示 `V9.11` 时继续使用此短链。当前官网显示 `V9.12`，同一短链返回 `i4Tools_v9.12.019_arm64.dmg`。

## 夜扫覆盖

版本检测由 `duo verify` 自动枚举 `vendor:cn.i4Tools.mac:stable`。本次实跑通过并解析出 `9.12.019`。配方只提供版本检测，因此安装包夜扫不枚举此目标。未签名 PKG 和载荷签名身份的实测见上。

2026-12-28，官方 Apple 芯片短链跳转至 `https://d-updater2.i4.cn/i4tools9/download/macos/arm64/i4Tools_v9.16.003_arm64.dmg`，Range 请求返回 206。VM 的 `duo verify` 读到 9.16.003。保留原来的 `d-updater.i4.cn`，不接受其他镜像名或 Intel 安装包，仍只检测。
