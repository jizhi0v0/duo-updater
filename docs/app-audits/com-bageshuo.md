# 网易叭哥说

官网 macOS 版的 Bundle ID 为 `com.bageshuo`，Developer ID Team 为 `HUW3H8NBU9`。官网下载 DMG 和应用内更新归档均包含 Apple Silicon 和 Intel 两种架构。

## 渠道与来源

| 副本 | 更新来源 | 结构化日志 | 安装 |
| --- | --- | --- | --- |
| 官网正式版 | 应用内置的 Tauri 更新清单，`updateTrack` 为 `direct` | 官网页面的 Mac 分组中公开的正式记录 | Apple Silicon 目标对应的 universal 更新归档 |
| 历史测试记录 | 官网把两条 Mac 日志标为 `testing`，未获得对应实包或可单独验证的测试更新清单 | 正式版日志跳过测试记录 | 历史测试副本的安装身份和更新行为待核实 |

官网下载和应用内更新走同一 Bundle ID。App Store 入口对应 iOS 产品，官网 Mac 入口直接提供 DMG。 [官网下载](https://bug.youdao.com/) · [官方更新清单](https://codown.youdao.com/bageshuo/latest.json)

## 检测与日志

Duo 从官方清单的 `version` 读产品版本。安装包 URL 来自 `platforms.darwin-aarch64`，安装沿用 Duo 的架构、签名身份和目标版本校验。

结构化日志读取官网请求的 JSON 中的 `data.platforms.mac`，按官网的日期和版本降序展示公开的正式记录。 [官网日志](https://bug.youdao.com/#/changelog) · [数据接口](https://iau-json-store.youdao.com/api/v1/runtime/projects/bageshuo/items?key=changelog)

## 夜扫覆盖

- 版本探测由 Vendor registry 枚举 `vendor:com.bageshuo:stable`。
- 结构化日志由 Changelog registry 枚举 `changelog:com.bageshuo:-`。
- 安装包检查由 Vendor registry 枚举 `install:vendor:com.bageshuo:stable`。
- 2026-12-08，`duo verify --only com.bageshuo` 的版本探测、结构化日志和日志覆盖三项通过，返回 24 条日志。`duo verify-install --only com.bageshuo` 下载并检查了 1.2.1 归档，结果为 `ok`，为首次安装身份观测。

## 历史与实测

- 2026-12-08，只读检查官网下载的 1.2.0 实包。主程序包含 `tauri-plugin-updater` 及官方清单地址，Info.plist 没有 `SUFeedURL`。1.2.1 DMG 和清单对应的 1.2.1 更新归档具有相同的 Bundle ID 和 Team ID，更新归档严格验签及 Gatekeeper 公证校验通过。
- 官网 Mac 日志有 24 条公开正式记录，最新为 2026-12-07 的 1.2.1。另有两条记录标为测试，其中一条对官网读者隐藏。
- Apple Silicon macOS 27.2 VM 的 `channel-verify` 对官方 1.2.0 实包识别为 Stable，生产更新链由 Vendor 应答 1.2.1，并显示 24 条日志和最新一版的 3 项更新内容。官网早期日志中的其余版本未逐一获得实包。
- 同一 VM 使用当前源码构建的 Developer ID 签名 CLI，在应用未运行时完成 1.2.0 → 1.2.1 原位升级。安装返回 `applied=true`，应用目录 inode 发生变化，更新后整包严格验签通过，Bundle ID 与 Team ID 保持一致。再次检查显示已是最新版。本轮未测试运行中更新和重启。
