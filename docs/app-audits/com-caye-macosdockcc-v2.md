# Tungsten Edge

> 2026-12-12 · S · [官网](https://tungstenedge.app/)正式版

## 分发与更新

[旧版 0.19.0](<https://tungstenedge.app/download/Tungsten-Edge-0.19.0.zip>) 与 [新版 0.19.1](<https://tungstenedge.app/download/Tungsten-Edge-0.19.1.zip>) 的 Bundle ID 均为 `com.caye.macosdockcc.v2`，Team 均为 `DRPT2MJQD5`。新版为 Universal，要求 macOS 12.0 或更高版本。[正式版 appcast](https://tungstenedge.app/appcast.xml) 中未见独立测试频道标签。

## 历史与实测

跟随应用所选的本地化 releaseNotesLink，按页面标题中的版本号和列表展示。厂商为不同语言提供不同页面，避免写死英文地址。

Apple Silicon macOS 27.2 虚拟机中两个包都通过严格代码签名与 Gatekeeper 公证检查。

## 一键安装

`channel-verify` 与 `duo check` 检测到正式版更新。执行 `duo install com.caye.macosdockcc.v2 --route sparkle --yes` 成功原位升级 0.19.0 (60) → 0.19.1 (61)。更新时核验了 Sparkle 归档签名。更新后严格代码签名检查通过，Team 未变，复检为最新。面板有 1 个版本，最新版有 7 条结构化说明。

## 夜扫覆盖

`sparkle:com.caye.macosdockcc.v2:stable` 登记正式版 feed 与新版公钥。

`duo verify-install --full --only com.caye.macosdockcc.v2` 首次核验通过，新版完整归档签名与登记公钥匹配。

`duo verify --changelog --only com.caye.macosdockcc.v2` 通过，`changelog:com.caye.macosdockcc.v2:-` 解析到 1 个版本。
