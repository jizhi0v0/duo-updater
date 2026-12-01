# Gemini API CLI

Google 的 [Gemini API CLI](https://github.com/google-gemini/gemini-api-cli) 安装命令为 `gemini-api`。
[官方脚本](https://github.com/google-gemini/gemini-api-cli/blob/main/scripts/install.sh)
优先安装到 `/usr/local/bin`，无写权限时回退到 `~/.local/bin`，也接受 `GEMINI_INSTALL_DIR`。

## 覆盖

- **检测**扫描两个默认目录，以及传入 Duo 进程的绝对 `GEMINI_INSTALL_DIR`。
  读取 Mach-O 架构和 Go 构建元数据中的主包与发布版本。Homebrew、Nix 和 App bundle 内的副本有各自的所有者。
- **发布与更新日志**来自官方 GitHub 最新稳定版和发布列表。发布归档包含 Apple Silicon 和 Intel 两种 macOS 构建，
  更新沿用被选副本的架构。
- **一键更新**要求将安装目录和可执行文件交给当前用户写入。软链接、硬链接、特殊权限、文件标志、带需保留的扩展属性或运行中的文件会被拦截。
  更新时先比对旧版官方归档内的可执行文件，再下载检查时选定的归档。每个归档先验证 GitHub 发布资产的 SHA-256，
  再确认其中的二进制版本和架构，通过后原子替换原文件。运行 `duo` 或打开 Duo Workbench 时无需 Gemini API 密钥。
- **夜扫**只枚举 App 来源，独立 CLI 没有夜扫目标。

## 历史与实测

2026-12-01，核对官方安装脚本与 [v0.3.0](https://github.com/google-gemini/gemini-api-cli/releases/tag/v0.3.0) 到
[v0.5.0](https://github.com/google-gemini/gemini-api-cli/releases/tag/v0.5.0) 的发布记录。
检查了 v0.3.0、v0.4.6、v0.5.0 的 arm64 文件与 v0.5.0 的 x86_64 文件，均以 Go 链接器的 `main.version` 记录版本。
