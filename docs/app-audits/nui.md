# nui

[`nui`](https://github.com/justrach/nanoui/blob/v0.14.13/docs/cli.md) 是 NanoUI 的项目构建和测试工具。
[官方脚本](https://github.com/justrach/nanoui/blob/v0.14.13/tools/install-nui.sh)
默认安装到 `~/.local/bin/nui`，支持 `NUI_INSTALL_DIR`、`--dir` 和源码构建。

## 覆盖

- **检测**扫描默认路径和当前进程显式收到的绝对 `NUI_INSTALL_DIR`，从 arm64 Mach-O 读取内嵌的稳定版本。
  使用 `--dir` 装到其他路径时，需把相同路径提供给 Duo 的 `NUI_INSTALL_DIR`。
  产品覆盖范围为 arm64，Rosetta 下安装的 x86_64 副本不在本次接入范围。预发布或无法识别版本标记的构建、Homebrew 或 Nix 等托管副本不走此 provider。
- **发布与更新日志**使用 `justrach/nanoui` 的 GitHub 正式发布 tag 和发布正文。
- **一键更新**仅提供给可写且归当前用户所有的官方独立副本。按已安装 tag 取官方 arm64 归档，
  校验 `SHA256SUMS`，再比较归档内 `nui` 与本地文件的字节。源码构建只在字节与正式发布相同的情况下可更新。
  取检查时选定的目标 tag，通过同样的摘要与版本校验后原子替换。软链接、硬链接、带隔离标记或额外文件属性的副本，以及
  运行中的副本不自动替换。
- **夜扫**只枚举 App 来源，独立 CLI 没有夜扫目标。

## 历史与实测

2026-11-30，确认 [v0.14.10](https://github.com/justrach/nanoui/releases/tag/v0.14.10)
起有 CLI 归档和 `SHA256SUMS`。v0.14.10、v0.14.12 和 v0.14.13 的 arm64 归档与官方摘要一致，
arm64 构建均有相同结构的版本标记。v0.14.13 的 arm64 文件为 linker ad-hoc 签名，最低目标 macOS 13。
