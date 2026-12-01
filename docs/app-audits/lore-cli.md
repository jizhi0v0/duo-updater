# Lore CLI

Epic Games 的 [Lore CLI](https://github.com/EpicGames/lore) 通过[官方安装脚本](https://github.com/EpicGames/lore/blob/v0.14.0/scripts/install.sh)默认装到 `~/.local/bin/lore`，脚本也接受 `LORE_INSTALL_DIR` 和 `--install-dir`。

## 覆盖

- **检测**检查官方默认位置、手动安装常用的 `/usr/local/bin/lore`，以及 Duo 进程收到的绝对 `LORE_INSTALL_DIR`。来自 Homebrew、Nix 和 Mac 应用捆绑包的副本由各自的来源管理。Duo 在私有临时目录内验证并执行 Epic 签名的 Apple Silicon 副本，用 `lore --version` 读取版本，只用三段发布版本与 GitHub 标签比较。
- **发布与更新日志**使用 [Epic 官方 GitHub Releases](https://github.com/EpicGames/lore/releases) 的稳定版标签和发布说明。只选择 `lore-v<version>-aarch64-apple-darwin.tar.gz`，发布页还单独提供桌面端、服务端、SDK 和调试包。
- **一键更新**对比旧版正式归档的可执行文件，校验新归档的 GitHub SHA-256、Epic Developer ID、签名标识、架构和实际版本，最后原子替换所选文件。软链接、硬链接、不可写文件、无法保留的文件属性及运行中的 Lore 会阻止替换。
- **夜扫**当前枚举 Mac 应用更新源，独立 Lore CLI 没有夜扫目标。

## 历史与实测

2026-12-02 在 Apple Silicon macOS VM 检查官方 `0.8.3`、`0.9.0`、`0.12.0`、`0.13.0` 和 `0.14.0` 的客户端。五个版本均使用 Team ID `96DBZ92D3Y` 和标识 `com.epicgames.lore`，并以 `lore <版本>+<构建号>` 报告版本。检查时的 11 个正式标签均提供同一命名规则的 arm64 客户端资产及 GitHub 摘要。
