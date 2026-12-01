# Downbit

2026-12-01 核对了本机安装的 arm64 稳定版 0.2.10。Bundle ID 为 `dev.egoist.downbit`，短版本号和构建号均为 `0.2.10`，Developer ID 的 Team ID 为 `GJE9R5VE87`。

## 更新检测与安装

可执行文件 `Downbit` 的 `__TEXT,__rodata` 内有一条 Darwin 更新清单地址，以及一个独立、以 NUL 结尾的 32 字节 Ed25519 公钥。安装副本使用这两项配置走 `MyGoUpdateSource`。

- 清单为 [update-darwin-arm64.json](https://github.com/egoist/downbit-support/releases/latest/download/update-darwin-arm64.json)。
- 公钥为 `WzJsOGNIuf6mcEqo5ff8jub+NoQQOEk4JXreLPYjgyQ=`。
- 0.2.10 清单提供当版 Markdown 更新说明、8,752,012 字节的 tar.gz 整包和从 0.2.9、0.2.8、0.2.7 升级的三个签名补丁。更新说明由 MyGo 源解析。此次核对覆盖发布物和补丁签名。[官方发行版](https://github.com/egoist/downbit-support/releases/tag/v0.2.10)

- 2026-12-01 在 macOS 27.2 VM 中，官方 DMG 和 tar.gz 中的 0.2.9 均通过 `duo install` 升至 0.2.10，各下载 879,453 字节。两份更新结果的文件内容一致，严格签名校验通过。

## 夜扫覆盖

`MyGoFeedCatalog` 的 `mygo:dev.egoist.downbit` 监测 arm64 稳定版。使用本次工作区构建的 CLI 运行 `duo verify --mygo --only dev.egoist.downbit`，选中 1 项，版本 `0.2.10`，状态 `ok`，无警告。独立用 OpenSSL 和安装副本的公钥校验了 0.2.9 → 0.2.10 补丁（879,453 字节），其 SHA-256 摘要上的 Ed25519 签名通过。
