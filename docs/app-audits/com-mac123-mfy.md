# 123 云盘

2026-12-12 在 Apple Silicon macOS 27.2 VM 实测官网正式版。Bundle ID `com.mac123.mfy`，Team `97UDLK6KVK`。3.3.1 与 3.3.2 的短版本和构建号均与对应文件名一致，最低系统 10.13。

## 更新检测与覆盖

[官网下载中心](https://www.123pan.com/Downloadclient/) 调用[公开版本接口](https://api.123278.com/sapi/version/phone/show)，需要请求头 `platform: web`。缺少该头或只传同名查询参数时只读到手机条目。Mac 条目的 `arm` 和 `amd` 对应两种架构。Duo 在 Apple Silicon 上只选 darwin/arm64 目录下的 arm64 DMG，并从同一链接读取版本。API 中的 332 是索引，应用版本为 3.3.2。

未见独立的测试渠道或旧 Bundle ID。未验证 Intel 副本迁移。Electron 的 app-update.yml 未给出可轮询的通用 URL。

## 一键安装

使用无需登录的公开 GA 整包，校验签名、Team、Bundle ID 和签名包短版本。官网响应未见 SHA-256、SHA-512 或差分资源。客户端差分能力、后台停放的缓存及复用未验证。两轮均下载 137,386,523 字节，未复用本地缓存。

- 退出态通过签名 Release CLI 从 3.3.1 升至 3.3.2，用时 22.9 秒，inode 977804 → 978633。
- 运行态重置到 3.3.1，启动后再安装，29.7 秒，inode 979090 → 980172。`duo restart` 后主进程 PID 85766 → 85856。
- 两轮均返回 installed 和 applied，复检 3.3.2 为最新。核对旧版备份、严格签名、Team 和 Gatekeeper 均通过。未登录验证文件同步。

## Changelog

公开版本接口的 Mac 条目有一条修复说明。日志抓取器不支持该接口必需的自定义请求头，本次未接入结构化日志。

## 夜扫覆盖

`duo verify --vendor --only com.mac123.mfy` 检查 `vendor:com.mac123.mfy:stable`。整包检查使用 `duo verify-install --full --only com.mac123.mfy`，对应 `vendor:com.mac123.mfy:stable`。

VM 实测两项通过。整包 137,386,523 字节，身份与 Team 一致。
