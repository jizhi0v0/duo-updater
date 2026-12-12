# 妙多 / Motiff

> 2026-12-12 · P+C · 国内版与国际版

## 分发与副本

[国内站](https://motiff.cn/download)和[国际站](https://motiff.com/download)的 Mac 下载按钮调用不同的产品接口。两者均为 Universal，最低系统 11.0。未见独立测试轨。

| 发行版 | bundle ID | Team | 产品 ID | DMG 文件名前缀 |
| --- | --- | --- | --- | --- |
| 妙多 | `com.Kanyun.Motiff` | FVZ5BMTHLQ | 41000004 | miaoduo- |
| Motiff | `com.Motiff.MotiffEng` | 27PXSBV2VX | 41000008 | Motiff_ |

## 更新检测与日志

- [国内接口](https://www.yuanfudao.com/tutor-app-version/win/app-versions/current?_productId=41000004&_hostProductId=41000004&version=0.0.0&platform=mac)及[国际接口](https://ke.cretaclass.com/tutor-app-version/win/app-versions/current?_productId=41000008&_hostProductId=41000008&version=0.0.0&platform=mac)均使用 `platform=mac`。Vendor 只接受 `currentVersion.version` 与对应发行版 `url` 中的 DMG 版本一致的响应，两个包不能交叉升级。接口提供包大小，未提供摘要。
- 同一响应的 `alert.alertText` 是当前桌面版的日志。按 JSON 字符串解码，仅覆盖当前一版。

## 历史与实测

2026-12-12 Apple Silicon macOS 27.2 VM。接入前 `channel-verify` 检查妙多 1.2.3（1.2.3.234085）、1.2.4（1.2.4.234310）均无更新源。
国际版对应的两个构建同样无更新源。四个样本均通过严格签名及公证检查。
接入后，两个 1.2.3 样本由 Vendor 检出各自的 1.2.4，原生面板均显示一个版本、一项修复，分别为中文和英文。

## 夜扫覆盖

同一 VM 分别以两个 bundle ID 运行 `duo verify --only` 与 `duo verify-install --only <ID> --full`。两组版本、结构化日志、完整 DMG 校验通过，国内包 198,553,372 字节，国际包 198,666,879 字节。

## 一键安装

Developer ID 签名 CLI 在上述 VM 通过 `duo install <ID> --yes` 分别原位升级未运行的妙多与 Motiff（1.2.3 → 1.2.4），复检已是最新版，严格签名、Team 与公证均通过。未验证运行中重启。
