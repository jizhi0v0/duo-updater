# Screen Studio

Bundle ID `com.timpler.screenstudio`。官网 [Electron 稳定版](https://screen.studio/download) 与 [Native beta](https://screen.studio/native) 共用 Bundle ID，包内名称分别是 `Screen Studio`、`Screen Studio Beta`，两种应用文件可放在同一目录。相同 Bundle ID 意味着系统按 ID 启动时不能指定版本，也不足以保证两个版本的偏好、项目或同时运行状态互相隔离。

两条 VendorProbe 规则各读其下载页的可见 Apple Silicon 下载按钮，并核对路径与文件名的版本相同。Native beta 由包内名称判轨，遵守官网 macOS 27 下载要求。Electron 的 [版本日志](https://screen.studio/changelog) 解析为结构化条目。Native 页面发布构建号和下载链接，该页无逐版更新说明。

## 夜扫覆盖

`vendor:com.timpler.screenstudio:stable` 和 `vendor:com.timpler.screenstudio:beta` 由 VendorProbe 注册表枚举，安装目标检查各自官方 DMG。低于 macOS 27 的夜扫主机会跳过 Native beta。Electron 日志走 `changelog:com.timpler.screenstudio:stable`。

## 历史与实测

2026-12-10 检查 Electron 4.2.1-5116、Native beta 5.0.1-310 和 5.0.1-311。两个 Native 实包的签名 Team 均为 `SXF593CX2N`，短版本包含发布构建号。

Apple Silicon macOS 27.2 VM 同时扫描两份官方应用，各自收到本轨更新。Electron 4.1.0-5005 → 4.2.1-5116，Native beta 5.0.1-310 → 5.0.1-311，两份 DMG 都完成原地替换。
