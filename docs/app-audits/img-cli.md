# img-cli

[djyde/img-cli](https://github.com/djyde/img-cli) 是独立命令行工具。官方的
[安装脚本](https://github.com/djyde/img-cli/blob/v0.2.1/install.sh) 将可执行文件放在
`~/.local/bin/img-cli`，也支持 `IMG_CLI_INSTALL_DIR` 覆盖目录。

## 覆盖

| 安装来源 | 检测和发布说明 | 一键更新 |
| --- | --- | --- |
| GitHub Releases 的 macOS arm64 压缩包，含官方脚本安装和手动解包 | 识别默认路径与传给 Duo 进程的绝对 `IMG_CLI_INSTALL_DIR`，读取 GitHub 稳定版及其结构化发布说明 | 仅替换可安全写入、字节与对应官方归档一致的文件 |
| `go install github.com/djyde/img-cli/cmd/img-cli@latest` | 由现有 Go 管理器扫描其配置的 Go bin 目录 | 沿用 Go 管理器及其工具链要求 |
| 任意其他目录、Intel/Rosetta 副本 | 自定义目录需要将 `IMG_CLI_INSTALL_DIR` 传给 Duo。官方脚本在 Apple Silicon 的 Rosetta 会话中也选择 arm64 | 手动放入的 Intel 归档继续由用户管理 |

安装来源之外，GitHub 当前只有稳定版。未发现 Homebrew 官方 formula 或 App bundle。
检查过程读取 Mach-O 和 Go 构建信息，要求正确的主包、模块、干净的 VCS 标记及稳定版模块版本。
常规 `go install` 构建不带这个 VCS 标记。若 Go 的 bin 目录和发行版安装目录重叠，
Duo 将识别到的官方发行版交给独立更新器。

## 一键更新

更新在原目录内原子替换可执行文件。Duo 使用发布 API 提供的 SHA-256 校验旧版及选中的新版归档，
只读取归档中的 `img-cli` 普通文件，并对照架构和版本。若旧版资产缺失或本地文件内容与官方发布不同，
更新在替换前停止。软链接、硬链接、运行中的文件和带需保留扩展属性等不可安全替换的副本会拦截。
更新不执行安装脚本，不读取或改写已保存的 provider 配置与 API 凭据。

## 夜扫覆盖

现有 `duo verify` / `duo verify-install` 枚举 App 的更新来源和安装包，
独立 CLI 没有对应夜扫目标。此处通过 VM 验证该 CLI 的发布包和实际升级路径。

## 历史与实测

2026-12-05 在 macOS 27.2 ARM64 VM 检查
[v0.1.0 至 v0.2.1](https://github.com/djyde/img-cli/releases) 的五个正式版。
每个 arm64 归档中的 `img-cli` 均为 ad-hoc 签名的 arm64 Mach-O，执行 `img-cli version`
返回对应版本。产物的 Go build info 主模块版本与发行 tag 一致。
