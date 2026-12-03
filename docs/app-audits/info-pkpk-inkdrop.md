# Inkdrop

## 覆盖

官网正式桌面版的 bundle ID 为 `info.pkpk.inkdrop`，Team 为 `LW2FS662E4`。厂商 CDN 与包内 S3 配置对应地址提供同一份稳定轨 macOS 清单。安装使用 `files` 中与清单版本一致、具备 SHA-512 的 ARM ZIP。结构化日志来自厂商公告 RSS，只读正式桌面版本标题。

[稳定轨清单](https://dist.inkdrop.app/releases/latest-mac.yml) · [厂商公告](https://forum.inkdrop.app/c/announcements/14)

## 历史与实测

2026-12-03 在 Apple Silicon macOS 27.3 检查 6.3.0、6.3.1 ARM ZIP。两包严格签名和 Gatekeeper 公证通过。6.3.1 的 ARM ZIP 与厂商清单内的 SHA-512 一致。两包的 updater 配置相同，清单顶层路径指向 Intel ZIP。公告流也包含移动版、开发公告和桌面候选版。

## 夜扫覆盖

VendorProbe、结构化日志和安装包均由配方注册自动枚举。安装目标为 `install:vendor:info.pkpk.inkdrop:stable`。预发行版使用厂商自带更新器，尚无经验证的独立公开清单。
