# Free Download Manager

## 分发和更新渠道

- 官网 `org.freedownloadmanager.fdm6` 以 Mac ARM 正式下载区作为版本来源。安装时校验滚动 DMG 的签名身份和包内版本，一键更新可从 Apple Silicon 上运行的同 Team Intel 旧副本迁移为原生包。
- Homebrew `free-download-manager` 用原有 Homebrew 所有权路径。
- 厂商共享更新日志带四段发布号，Mac 包用前三段作为版本。结构化日志按三段对齐，并保留厂商的平台标签。

[官网下载](https://www.freedownloadmanager.org/download.htm) · [厂商日志](https://www.freedownloadmanager.org/changelog.htm)

## 历史与实测

2026-12-03 检查官网的 6.30.3（x86_64）和 6.36.0（arm64）。两包的 Team 都是 `8CK79SY7LA`，严格签名和 Gatekeeper 公证通过。官网下载列出 ARM 和 Intel 分包，另有旧系统包。

在 Apple Silicon macOS 27.2 VM 用签名 Release CLI 将 6.30.3 Intel 版原地升至 6.36.0 ARM。新版启动成功，复查为最新，严格签名和 Gatekeeper 公证通过。生产日志读取 32 个版本条目，6.36.0 有七条。VM 未测试浏览器扩展。

## 夜扫覆盖

- `vendor:org.freedownloadmanager.fdm6:stable` 检查 Mac ARM 正式版，`install:vendor:org.freedownloadmanager.fdm6:stable` 检查滚动 DMG。
- `changelog:org.freedownloadmanager.fdm6:-` 检查厂商共享日志。

用同一签名 CLI 的 `duo verify --only org.freedownloadmanager.fdm6` 和串行 `duo verify-install --only org.freedownloadmanager.fdm6 --full` 通过当前源、结构化日志和完整 6.36.0 ARM DMG 检查。
