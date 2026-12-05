# Changes 与 Tempo

| 官网副本 | Bundle ID | 检测与一键更新 | 更新日志 |
| --- | --- | --- | --- |
| Changes 2.x | `dev.aoyama.changes` | GitHub 正式发布的通用 `Changes.zip`，当前版本要求 macOS 26.0 | GitHub 发布正文 |
| Tempo 1.x | `dev.aoyama.tempo` | GitHub 的 `v1.` 标签下发布的 `Tempo.zip`，当前版本要求 macOS 14.6 | GitHub 发布正文 |

两条规则共用厂商仓库，分别匹配各自的包名。Tempo 从标签引用中按数值查找 1.x 的发布，避免较新的 Changes 发布把 Tempo 挤出列表。Tempo 只接受标签与请求一致、发布状态明确的正式条目。带候选版后缀的标签也不会进入这一轨。Tempo 副本保留其仍可运行的版本系列。厂商的安装说明按系统版本分别提供两款 app，Changes 使用独立身份，Duo 不跨 bundle ID 替换。Homebrew 所有的 Changes 副本继续由 Brew 更新。

发布记录中 Changes 的公开候选包为 `v2.0-beta`。它和正式 2.0 的短版本都是 `2.0`，使用同一身份。该副本沿正式轨升级，规则排除带后缀的候选标签。官网提供的 GitHub 归档可手动下载，Duo 复用现有 GitHub 摘要和签名检查，并核对 Team ID、bundle ID 和目标 macOS 版本。签名包内的短版本必须与 GitHub 标签对应。

## 历史与实测

2026-12-05 在 Apple Silicon macOS 27.2 VM 检查了官方 Changes 2.0 Beta、2.4、2.5 和 Tempo 1.18。四个包均为通用架构、Team ID `JRA6VW2DG4`，通过严格签名及 Gatekeeper 检查。旧版 Duo 检查 Changes 2.4 和 Tempo 1.18 时均无应答源。

Developer ID 签名的首轮 Release CLI 将退出中的 Changes 2.4 原地更新到 2.5，将 Tempo 1.17 原地更新到 1.18。两份新包通过严格签名和 Gatekeeper。生产日志面板分别读到 3 项和 16 项。Changes 2.0 Beta 样本识别到 2.5 正式版。

## 夜扫覆盖

现有 GitHub 注册表枚举 `github:maoyama/Changes:stable` 和 `github:maoyama/Changes:stable:tempo`。整包检查在两条标识前加 `install:`，分别下载 Changes 和 Tempo 的 ZIP。2026-12-05，VM 的在线检查与完整安装包核验均通过，解析的正式版分别为 2.5 和 1.18。

[厂商安装说明](https://github.com/maoyama/Changes#installation) · [Changes 2.5](https://github.com/maoyama/Changes/releases/tag/v2.5) · [Tempo 1.18](https://github.com/maoyama/Changes/releases/tag/v1.18)
