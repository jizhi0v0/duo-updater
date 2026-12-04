# Douyin Open CLI（抖音开放 CLI）

[官方安装脚本](https://lf-aihub.douyinpic.com/obj/developer/douyin-open-cli/install.sh)
默认把 `douyin-open-cli` 放到 `~/.local/bin`，并安装一份由安装器管理的 Skill。
[官方指南](https://lf-aihub.douyinpic.com/obj/developer/douyin-open-cli/douyin-open-cli-installation-guide.md)
说明了自定义目录、渠道标记和更新流程。

## 覆盖

- **检测**扫描默认目录和 Duo 进程的绝对 `PATH` 目录。通过 Mach-O 内的 Go 主模块、主包和版本识别原生可执行文件。
  自定义 `--bin-dir` 需要出现在 Duo 的 `PATH` 中。包管理器的软链接及已知管理目录由其所属来源处理。
- **发布**使用安装器的[版本接口](https://open.douyin.com/api/douyin/v1/cli/version/)。
  五个投放渠道共用版本接口与归档，渠道标记用于请求归因。非正式版本和使用自定义发行源的副本只显示安装信息。
- **更新**针对具有官方安装收据的旧版提供可复制的 `self update` 命令。归档的 SHA-256 供上游更新器验证下载包。
  已发布的二进制使用 ad hoc 签名，官方清单只有归档摘要。Duo 的单文件原位更新无法同时更新 Skill，
  Duo 因此通过终端命令交由官方更新器完成这一事务。
- **更新日志**发行目录提供安装指南、版本和 SHA-256 清单。调研时未找到厂商公开的逐版本发布日志。

## 夜扫覆盖

`duo verify` 和 `duo verify-install` 枚举 App recipe 和审计过的 App feed，独立 CLI 没有夜扫目标。

## 历史与实测

2026-12-04，macOS 27.2 (26B123) Apple Silicon VM。官方归档 1.0.1、1.0.2、1.0.3
具有相同的 Go 主模块和主包，模块版本分别对应各自发行版本。运行 1.0.2 的官方 `self update`
后，二进制报告 1.0.3，安装的 Skill 内容与 1.0.3 归档一致。
