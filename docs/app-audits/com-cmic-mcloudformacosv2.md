# 中国移动云盘

审计日期 2026-12-12。官网 Mac 正式版，Bundle ID `com.cmic.mcloudForMacOSV2`，Team `MFJCTVDYG8`。

## 覆盖与检测

[官方下载中心](https://yun.139.com/w/#/client?type=mac) 请求 `AdInfoFilter/getAdInfos`，使用下载位 2016、web 客户端和渠道 10000034。公开请求无需账号，返回的 Mac 项同时包含 Intel 和 Apple 芯片版。Duo 只从带 `-arm.dmg` 的链接读取版本和安装资产。

- 4.3.2 与 4.3.3 的应用短版本、构建号都与文件名的三段产品版本一致。`-000-` 和 `-001-` 不是应用版本。4.3.3 两种后缀的 arm 包均为 4.3.3。不能据此区分同一版本的重新打包。
- [Homebrew mcloud](https://formulae.brew.sh/cask/mcloud) 的更新 API 以 clientType 8 查询只返回 Intel 链接。DMG 中的 Electron 配置指向 localhost，不能作为公开更新源。Duo 直接读取下载中心提供的 arm 链接，不从 Intel URL 猜测。
- 此次覆盖官网 Apple Silicon 包。官网对两种架构列出同一 Mac 版本，最低系统版本 10.13。未发现独立 Mac 测试版或需要迁移的旧 Bundle ID，未实测 Rosetta 副本。Homebrew 安装仍由既有来源选择规则处理。

## 一键安装

官网提供可拖放的完整 DMG，未见 SHA-256、SHA-512 或差分链接。Duo 校验签名、Team、Bundle ID 和下载包短版本，不复用未验证的本地缓存。

## Changelog

下载中心描述字段为产品介绍和系统要求。另一个查询接口的说明对应 Intel 下载，未证实与 arm 发布逐版一致。当前不显示结构化日志。

## 夜扫覆盖

`duo verify --vendor --only com.cmic.mcloudForMacOSV2` 检查 `vendor:com.cmic.mcloudForMacOSV2:stable`。`duo verify-install --full --only com.cmic.mcloudForMacOSV2` 检查 `install:vendor:com.cmic.mcloudForMacOSV2:stable`。

## 真包验证

Apple Silicon macOS 27.2 VM 只读挂载 4.3.2-000、4.3.3-000、4.3.3-001 arm DMG，签名严格校验与公证均通过，Team 一致。`channel-verify <应用> --expect stable` 对 4.3.2 提供 4.3.3，对官网的 4.3.3-001 判定为最新。

VM 用 Developer ID 签名的 Release CLI 将 4.3.2 更新至 4.3.3。关闭时与运行时安装均成功，应用目录 inode 改变，签名严格校验、公证与升级后版本复检通过。运行中升级后 `duo restart` 报告已重启，但起初未观测到新进程，手动打开后确认 4.3.3 运行。未验证登录后的同步。上述夜扫命令均通过，完整 DMG 为 182,374,184 字节。
