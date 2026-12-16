# 语雀

审计日期 2026-12-12。官网桌面正式版，Bundle ID `com.yuque.app`，Team `BPM6A296T5`。

## 覆盖与检测

[下载页](https://www.yuque.com/download/) 的编码 JSON 中，`macDownLoadURL` 指向当前通用 DMG，`macLowDownLoadURL` 仍指向 3.4.7 的旧系统包。两个真包的短版本和构建号都只有三段。Duo 用前三段比较，保留可选的第四段和路径中的下载标识来定位完整 DMG。同一个三段版本的重新打包无法按这两个字段区分。

| 官网包 | 两个 plist 版本字段 | 更新判断 |
|---|---|---|
| 4.1.7.1320 | 4.1.7 | 有 4.2.1 |
| 4.2.1.1333 | 4.2.1 | 已是最新版 |

- 两版均为 Universal，当前包的最低系统版本是 10.15。Duo 支持的 macOS 版本可使用当前包。旧系统下载项不作为另一个正式渠道。
- 没有 SUFeedURL 或 app-update.yml。官网未列出 Mac 公测通道、其他桌面 Bundle ID 或按架构区分的下载。浏览器扩展与移动版各有下载链接，不参与此规则。
- [Homebrew yuque](https://formulae.brew.sh/cask/yuque) 也采用官网通用包，交由现有 Homebrew 来源处理。

## 一键安装

官网下载提供独立应用 DMG，未列出 SHA-256、SHA-512 或差分包。Duo 下载当前版本的完整包，验证签名、Team、Bundle ID 与应用短版本。不复用未确认来源的缓存。

## Changelog

官网配置的 changelog 指向浏览器扩展，未找到有 Mac 桌面版本号的公开日志。未接结构化日志。

## 夜扫覆盖

`duo verify --vendor --only com.yuque.app` 检查 `vendor:com.yuque.app:stable`。`duo verify-install --full --only com.yuque.app` 检查 `install:vendor:com.yuque.app:stable`。

## 真包验证

Apple Silicon macOS 27.2 VM 只读挂载上述两版 DMG。签名严格校验与公证均通过，Team 相同。使用 `channel-verify <应用> --expect stable` 复验。

VM 用 Developer ID 签名的 Release CLI 将 4.1.7 原地更新至 4.2.1。关闭时与运行中安装均成功，目录 inode 改变，签名严格校验、公证及更新后版本复检通过。运行中升级后，语雀窗口仍在，`duo restart` 报告应用仍在运行并保留原进程。上述夜扫命令均通过，完整 DMG 为 197,183,233 字节。

仅对验证用的旧进程发送退出信号，再手动打开新版，确认新进程运行。没有验证登录后的编辑或文档同步。

2026-12-16 官网当前 Mac 链接的目录和文件名均使用 4.2.7，挂载 DMG 读取短版本和构建号均为 4.2.7，签名团队与旧版一致。
