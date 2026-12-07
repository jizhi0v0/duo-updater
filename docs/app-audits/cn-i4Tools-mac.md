# 爱思助手（Mac）

2026-12-07 在 Apple Silicon macOS 27.2（26B123）VM 从官网下载 Apple 芯片版。官网页面显示 V9.12，下载链接跳转至 `i4Tools_v9.12.019_arm64.dmg`。只读挂载并展开其中的 `i4tools_arm64.pkg`。载荷 `i4Tools.app` 的 bundle ID 为 `cn.i4Tools.mac`，营销版本和构建号均为 `9.12.019`。

- **更新检测**。样本没有 `SUFeedURL`。官网页面的 V9.12 缺少第三段构建信息，且短链接按发行件变化，未接入 Duo 检测。
- **一键安装**。`pkgutil --check-signature` 认定 PKG 未签名，Gatekeeper 拒绝安装。应用无 Apple Team ID，Gatekeeper 也拒绝其执行。样本仅作静态检查。现有 PKG 安装要求经过校验的 Developer ID Installer 签名，因此此包不符合接入条件。
- **结构化日志及夜扫**。未核实可对应该 Mac 构建的公开逐版日志，也未注册安装包夜扫目标。

[官网产品中心](https://www.i4.cn/install) · [厂商 Mac Gatekeeper 说明](https://m.i4.cn/article/39414.html)
